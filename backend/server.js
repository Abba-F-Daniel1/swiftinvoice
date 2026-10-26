require('dotenv').config();
const express = require('express');
const cors = require('cors');
const routes = require('./routes');
const authenticateToken = require('./middleware/auth');

const app = express();

// Enable CORS — restrict to the deployed frontend origin
const allowedOrigins = (process.env.FRONTEND_URL || 'http://localhost:5173')
  .split(',')
  .map(origin => origin.trim());
app.use(cors({ origin: allowedOrigins }));

// Parse JSON bodies
app.use(express.json());

// Parse URL-encoded bodies
app.use(express.urlencoded({ extended: true }));

// Add request logging (path only — bodies may contain PII)
app.use((req, res, next) => {
  console.log(`${req.method} ${req.path}`);
  next();
});

app.get('/health', (req, res) => {
  res.json({ status: 'ok' });
});

// Middleware
app.use(authenticateToken); // Use the authentication middleware

// Use routes
app.use('/', routes);


// Error handling middleware
app.use((err, req, res, next) => {
  console.error('Error:', err);
  res.status(500).json({ error: 'Internal server error' });
});

const PORT = process.env.PORT || 9000;

app.listen(PORT, () => {
  console.log(`Server running on port ${PORT}`);
});