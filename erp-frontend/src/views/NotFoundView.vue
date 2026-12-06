<script setup lang="ts">
import { useRoute, useRouter } from 'vue-router'
import { ElButton, ElResult } from 'element-plus'

const route = useRoute()
const router = useRouter()
</script>

<template>
  <section class="status-page">
    <ElResult
      icon="info"
      title="404 · 页面不存在"
      :sub-title="`没有找到 ${route.fullPath} 对应的管理页面。`"
    >
      <template #extra>
        <ElButton type="primary" @click="router.push('/workspace')">返回工作台</ElButton>
      </template>
    </ElResult>
  </section>
</template>
