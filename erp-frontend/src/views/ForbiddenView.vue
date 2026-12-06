<script setup lang="ts">
import { computed } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { ElButton, ElResult } from 'element-plus'
import { useAuthStore } from '../stores/auth'

const route = useRoute()
const router = useRouter()
const auth = useAuthStore()

const blockedPath = computed(() =>
  typeof route.query.from === 'string' ? route.query.from : '目标页面',
)
</script>

<template>
  <section class="status-page">
    <ElResult icon="warning" title="403 · 无访问权限" :sub-title="`当前账号不能访问 ${blockedPath}`">
      <template #extra>
        <p class="muted-text">
          登录用户：{{ auth.user?.displayName ?? '-' }}（{{ auth.user?.username ?? '-' }}）。
          路由守卫使用 /api/auth/me 返回的权限判断，后端接口仍会独立鉴权。
        </p>
        <ElButton type="primary" @click="router.push('/workspace')">返回工作台</ElButton>
      </template>
    </ElResult>
  </section>
</template>
