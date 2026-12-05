import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'

const devGatewayTarget = 'http://127.0.0.1:8080'

export default defineConfig({
  plugins: [vue()],
  server: {
    host: '127.0.0.1',
    port: 5173,
    proxy: {
      '/api/health': {
        target: devGatewayTarget,
        changeOrigin: true,
        rewrite: () => '/actuator/health/readiness',
      },
      '/api': {
        target: devGatewayTarget,
        changeOrigin: true,
      },
    },
  },
})
