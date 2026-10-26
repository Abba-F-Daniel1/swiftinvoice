const express = require('express');
const router = express.Router();
const multer = require('multer');
const supabase = require('../config/supabase');
const pdfService = require('../services/pdfService');
const path = require('node:path');
const { getAuth } = require('@clerk/express');

// Multer configuration
const upload = multer({
  storage: multer.memoryStorage(),
  limits: {
    fileSize: 10 * 1024 * 1024 // 10MB limit
  },
  fileFilter: (req, file, cb) => {
    // PDFKit only decodes PNG/JPEG — reject other image types at upload
    // so stored logos never break PDF generation.
    if (file.mimetype === 'image/png' || file.mimetype === 'image/jpeg') {
      cb(null, true);
    } else {
      cb(new Error('Only PNG or JPEG logos are allowed'), false);
    }
  }
});

// Map multer/file-filter rejections to 400 instead of the generic 500 path
const handleLogoUpload = (req, res, next) =>
  upload.single('logo')(req, res, (err) =>
    err ? res.status(400).json({ error: err.message }) : next());

// Invoice Routes
router.post('/invoices', handleLogoUpload, async (req, res) => {
  try {
    const { client_id, items } = req.body;

    const parsedItems = typeof items === 'string' ? JSON.parse(items) : items;
    if (!client_id || !Array.isArray(parsedItems) || parsedItems.length === 0) {
      return res.status(400).json({ error: 'client_id and a non-empty items array are required' });
    }
    for (const item of parsedItems) {
      const quantity = Number(item.quantity);
      const rate = Number(item.rate);
      if (!item.service_name || !Number.isFinite(quantity) || quantity <= 0 || !Number.isFinite(rate) || rate < 0) {
        return res.status(400).json({ error: 'Each item requires service_name, quantity > 0, and rate >= 0' });
      }
    }

    // Verify the client belongs to the caller before linking the invoice.
    const { data: client, error: clientError } = await supabase
      .from('clients')
      .select('id')
      .eq('id', client_id)
      .eq('user_id', getAuth(req).userId)
      .maybeSingle();

    if (clientError) throw clientError;
    if (!client) {
      return res.status(404).json({ error: 'Client not found' });
    }

    let logo_url = null;

    if (req.file) {
      try {
        const { uploadLogo } = require('../config/storage');
        logo_url = await uploadLogo(req.file);
      } catch (uploadError) {
        console.error('Logo upload failed:', uploadError);
      }
    }

    const { data: invoice, error: invoiceError } = await supabase
      .from('invoices')
      .insert([{ client_id, logo_url, status: 'draft', user_id: getAuth(req).userId }])
      .select()
      .single();

    if (invoiceError) throw invoiceError;

    const itemRows = parsedItems.map(item => ({
      invoice_id: invoice.id,
      service_name: item.service_name,
      description: item.description,
      quantity: item.quantity,
      rate: item.rate
    }));

    const { error: itemsError } = await supabase
      .from('invoice_items')
      .insert(itemRows);

    if (itemsError) {
      await supabase.from('invoices').delete().eq('id', invoice.id);
      throw itemsError;
    }

    res.status(201).json(invoice);
  } catch (error) {
    console.error('Error creating invoice:', error);
    res.status(500).json({ error: 'Internal server error' });
  }
});

router.get('/invoices', async (req, res) => {
  try {
    const { data: invoices, error } = await supabase
      .from('invoices')
      .select('*, client:clients(*), items:invoice_items(*)')
      .eq('user_id', getAuth(req).userId)
      .order('created_at', { ascending: false });

    if (error) throw error;
    res.json(invoices);
  } catch (error) {
    console.error('Error fetching invoices:', error);
    res.status(500).json({ error: 'Internal server error' });
  }
});

router.get('/invoices/:id/download', async (req, res) => {
  try {
    const { id } = req.params;

    const { data: invoice, error } = await supabase
      .from('invoices')
      .select(`
        *,
        client:clients(*),
        items:invoice_items(*)
      `)
      .eq('id', id)
      .eq('user_id', getAuth(req).userId)
      .maybeSingle();

    if (error) throw error;
    if (!invoice) {
      return res.status(404).json({ error: 'Invoice not found' });
    }

    const pdfPath = await pdfService.generateInvoicePDF(invoice);

    res.download(pdfPath, `invoice-${id}.pdf`, (err) => {
      pdfService.cleanup(path.dirname(pdfPath));
      if (err && !res.headersSent) {
        res.status(500).json({ error: 'Error sending file' });
      }
    });
  } catch (error) {
    console.error('Error generating PDF:', error);
    if (!res.headersSent) {
      res.status(500).json({ error: 'Internal server error' });
    }
  }
});

router.patch('/invoices/:id/status', async (req, res) => {
  try {
    const { id } = req.params;
    const { status } = req.body;

    const validStatuses = ['draft', 'sent', 'paid', 'overdue'];
    if (!validStatuses.includes(status)) {
      return res.status(400).json({ error: 'Invalid status' });
    }

    const { data, error } = await supabase
      .from('invoices')
      .update({ status })
      .eq('id', id)
      .eq('user_id', getAuth(req).userId)
      .select()
      .maybeSingle();

    if (error) throw error;
    if (!data) {
      return res.status(404).json({ error: 'Invoice not found' });
    }
    res.json(data);
  } catch (error) {
    console.error('Error updating invoice status:', error);
    res.status(500).json({ error: 'Internal server error' });
  }
});

router.delete('/invoices/:id', async (req, res) => {
  try {
    const { id } = req.params;

    const { data: owned, error: ownershipError } = await supabase
      .from('invoices')
      .select('id')
      .eq('id', id)
      .eq('user_id', getAuth(req).userId)
      .maybeSingle();

    if (ownershipError) throw ownershipError;
    if (!owned) {
      return res.status(404).json({ error: 'Invoice not found' });
    }

    const { error: itemsError } = await supabase
      .from('invoice_items')
      .delete()
      .eq('invoice_id', id);

    if (itemsError) throw itemsError;

    const { error } = await supabase
      .from('invoices')
      .delete()
      .eq('id', id)
      .eq('user_id', getAuth(req).userId);

    if (error) throw error;
    res.status(204).send();
  } catch (error) {
    console.error('Error deleting invoice:', error);
    res.status(500).json({ error: 'Internal server error' });
  }
});

// Client Routes
router.get('/clients', async (req, res) => {
  try {
    const { data, error } = await supabase
      .from('clients')
      .select('*')
      .eq('user_id', getAuth(req).userId)
      .order('created_at', { ascending: false });

    if (error) throw error;
    res.json(data || []);
  } catch (error) {
    console.error('Error fetching clients:', error);
    res.status(500).json({ error: 'Internal server error' });
  }
});

router.post('/clients', async (req, res) => {
  try {
    const { name, email, company } = req.body;
    if (!name) {
      return res.status(400).json({ error: 'name is required' });
    }

    const { data, error } = await supabase
      .from('clients')
      .insert([{ name, email, company, user_id: getAuth(req).userId }])
      .select()
      .single();

    if (error) throw error;
    res.status(201).json(data);
  } catch (error) {
    console.error('Error creating client:', error);
    res.status(500).json({ error: 'Internal server error' });
  }
});

router.put('/clients/:id', async (req, res) => {
  try {
    const { id } = req.params;
    const { name, email, company } = req.body;
    if (!name) {
      return res.status(400).json({ error: 'name is required' });
    }

    const { data, error } = await supabase
      .from('clients')
      .update({ name, email, company })
      .eq('id', id)
      .eq('user_id', getAuth(req).userId)
      .select()
      .maybeSingle();

    if (error) throw error;
    if (!data) {
      return res.status(404).json({ error: 'Client not found' });
    }
    res.json(data);
  } catch (error) {
    console.error('Error updating client:', error);
    res.status(500).json({ error: 'Internal server error' });
  }
});

router.delete('/clients/:id', async (req, res) => {
  try {
    const { id } = req.params;

    const { data: owned, error: ownershipError } = await supabase
      .from('clients')
      .select('id')
      .eq('id', id)
      .eq('user_id', getAuth(req).userId)
      .maybeSingle();

    if (ownershipError) throw ownershipError;
    if (!owned) {
      return res.status(404).json({ error: 'Client not found' });
    }

    const { data: invoices, error: invoiceError } = await supabase
      .from('invoices')
      .select('id')
      .eq('client_id', id)
      .eq('user_id', getAuth(req).userId);

    if (invoiceError) throw invoiceError;

    if (invoices?.length > 0) {
      return res.status(400).json({
        error: 'Cannot delete client with existing invoices'
      });
    }

    const { error } = await supabase
      .from('clients')
      .delete()
      .eq('id', id)
      .eq('user_id', getAuth(req).userId);

    if (error) throw error;
    res.status(204).send();
  } catch (error) {
    console.error('Error deleting client:', error);
    res.status(500).json({ error: 'Internal server error' });
  }
});

// Service Routes
router.get('/services', async (req, res) => {
  try {
    const { data, error } = await supabase
      .from('services')
      .select('*')
      .eq('user_id', getAuth(req).userId)
      .order('created_at', { ascending: false });

    if (error) throw error;
    res.json(data || []);
  } catch (error) {
    console.error('Error fetching services:', error);
    res.status(500).json({ error: 'Internal server error' });
  }
});

router.post('/services', async (req, res) => {
  try {
    const { description, rate } = req.body;
    if (!description || !Number.isFinite(Number(rate)) || Number(rate) < 0) {
      return res.status(400).json({ error: 'description and a rate >= 0 are required' });
    }

    const { data, error } = await supabase
      .from('services')
      .insert([{ description, rate, user_id: getAuth(req).userId }])
      .select()
      .single();

    if (error) throw error;
    res.status(201).json(data);
  } catch (error) {
    console.error('Error creating service:', error);
    res.status(500).json({ error: 'Internal server error' });
  }
});

module.exports = router;
