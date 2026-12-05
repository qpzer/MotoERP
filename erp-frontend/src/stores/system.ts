import { ref } from 'vue'
import { defineStore } from 'pinia'

export type GatewayState = 'idle' | 'checking' | 'up' | 'degraded' | 'down'

interface HealthPayload {
  status?: string
}

export const useSystemStatusStore = defineStore('system-status', () => {
  const gatewayState = ref<GatewayState>('idle')
  const gatewayDetail = ref('尚未检查 Gateway 就绪端点。')
  const checkedAt = ref<string | null>(null)

  async function checkGateway(): Promise<void> {
    gatewayState.value = 'checking'
    gatewayDetail.value = '正在通过同源 /api/health 检查 Gateway...'

    try {
      const response = await fetch('/api/health', {
        cache: 'no-store',
        headers: { Accept: 'application/json' },
      })

      if (!response.ok) {
        throw new Error(`HTTP ${response.status}`)
      }

      const payload = (await response.json()) as HealthPayload
      const status = payload.status?.toUpperCase() ?? 'UNKNOWN'

      gatewayState.value = status === 'UP' ? 'up' : 'degraded'
      gatewayDetail.value =
        status === 'UP'
          ? 'Gateway 就绪端点返回 UP。'
          : `Gateway 就绪端点返回 ${status}，需查看 Gateway 日志与依赖状态。`
    } catch (error) {
      gatewayState.value = 'down'
      gatewayDetail.value = `Gateway 暂不可达：${
        error instanceof Error ? error.message : '未知错误'
      }`
    } finally {
      checkedAt.value = new Date().toLocaleString('zh-CN', { hour12: false })
    }
  }

  return {
    gatewayState,
    gatewayDetail,
    checkedAt,
    checkGateway,
  }
})
