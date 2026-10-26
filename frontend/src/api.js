import axios from 'axios';

const api = axios.create({
  baseURL: import.meta.env.VITE_API_URL || 'http://localhost:9000',
});

let tokenGetter = null;

export function setTokenGetter(getter) {
  tokenGetter = getter;
}

// Attach a fresh Clerk token to each request (tokens expire ~60s, so they
// are never cached — getToken() is called per request).
api.interceptors.request.use(async (config) => {
  const token = tokenGetter ? await tokenGetter() : null;
  if (token) {
    config.headers.Authorization = `Bearer ${token}`;
  }
  return config;
});

export default api;
