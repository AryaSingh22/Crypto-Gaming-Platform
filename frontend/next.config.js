/** @type {import('next').NextConfig} */
module.exports = {
  outputFileTracingRoot: __dirname,
  reactStrictMode: true,
  devIndicators: false,
  experimental: { cpus: 3 },
}
