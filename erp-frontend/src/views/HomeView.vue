<script setup lang="ts">
import { computed, onMounted } from 'vue'
import { storeToRefs } from 'pinia'
import { RouterLink } from 'vue-router'
import {
  ElAlert,
  ElButton,
  ElCard,
  ElDescriptions,
  ElDescriptionsItem,
  ElTag,
} from 'element-plus'
import { useSystemStatusStore, type GatewayState } from '../stores/system'

type TagType = 'primary' | 'success' | 'info' | 'warning' | 'danger'

const stateMeta: Record<GatewayState, { label: string; tag: TagType }> = {
  idle: { label: '未检查', tag: 'info' },
  checking: { label: '检查中', tag: 'warning' },
  up: { label: 'UP', tag: 'success' },
  degraded: { label: 'DEGRADED', tag: 'warning' },
  down: { label: '不可达', tag: 'danger' },
}

const statusStore = useSystemStatusStore()
const { gatewayState, gatewayDetail, checkedAt } = storeToRefs(statusStore)
const meta = computed(() => stateMeta[gatewayState.value])

onMounted(() => {
  void statusStore.checkGateway()
})
</script>

<template>
  <section class="page">
    <div class="page-heading">
      <div>
        <h1>系统状态</h1>
        <p>
          只展示通过同源 <code>/api</code> 实际读取到的 Gateway 就绪结果，不生成模拟状态。
        </p>
      </div>
      <ElButton
        type="primary"
        :loading="gatewayState === 'checking'"
        @click="statusStore.checkGateway()"
      >
        重新检查
      </ElButton>
    </div>

    <ElCard class="status-card">
      <template #header>
        <div class="card-heading">
          <span>Gateway 就绪状态</span>
          <ElTag :type="meta.tag" effect="dark">{{ meta.label }}</ElTag>
        </div>
      </template>

      <p class="status-detail">{{ gatewayDetail }}</p>

      <ElDescriptions :column="1" border>
        <ElDescriptionsItem label="检查路径">同源 /api/health</ElDescriptionsItem>
        <ElDescriptionsItem label="最近检查">{{ checkedAt ?? '尚未检查' }}</ElDescriptionsItem>
        <ElDescriptionsItem label="结果范围">
          仅代表 Gateway 就绪端点；中间件与服务注册状态需按阶段 1 验收脚本独立检查。
        </ElDescriptionsItem>
      </ElDescriptions>

      <ElAlert
        v-if="gatewayState === 'down'"
        class="status-alert"
        type="error"
        :closable="false"
        show-icon
        title="Gateway 当前不可达"
      >
        请确认 Gateway 容器已启动且 Nginx 或开发代理可以访问它。本页面不会把失败显示为成功。
      </ElAlert>
    </ElCard>

    <div class="entry-grid">
      <ElCard>
        <template #header>中间件学习演示</template>
        <p>查看 Nacos、Seata、RocketMQ 与 Sentinel 的阶段 1 学习入口和观察点。</p>
        <RouterLink class="text-link" to="/demos">进入演示入口</RouterLink>
      </ElCard>

      <ElCard>
        <template #header>访问边界</template>
        <p>
          浏览器只访问当前前端源；API 经 Nginx 同源 <code>/api</code> 转发到 Gateway，
          不保存数据库或中间件地址。
        </p>
      </ElCard>
    </div>
  </section>
</template>
