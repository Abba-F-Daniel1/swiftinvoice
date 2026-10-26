const { clerkClient } = require('@clerk/express');

// Reads process.env.CLERK_SECRET_KEY from the environment.
module.exports = clerkClient;
