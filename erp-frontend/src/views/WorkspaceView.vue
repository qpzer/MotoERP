<script setup lang="ts">
import { computed, onMounted } from 'vue'
import { RouterLink } from 'vue-router'
import { storeToRefs } from 'pinia'
import {
  ElButton,
  ElCard,
  ElDescriptions,
  ElDescriptionsItem,
  ElTag,
} from 'element-plus'
import ApiErrorAlert from '../components/ApiErrorAlert.vue'
import { useAuthStore } from '../stores/auth'
import { useSystemStatusStore, type GatewayState } from '../stores/system'
import { notifyApiError } from '../utils/notify'
import type { MenuNode } from '../api/types'

type TagType = 'primary' | 'success' | 'info' | 'warning' | 'danger'

const stateMeta: Record<GatewayState, { label: string; tag: TagType }> = {
  idle: { label: '未检查', tag: 'info' },
  checking: { label: '检查中', tag: 'warning' },
  up: { label: 'UP', tag: 'success' },
  degraded: { label: 'DEGRADED', tag: 'warning' },
  down: { label: '不可达', tag: 'danger' },
}

const roleLabels: Record<string, string> = {
  ADMIN: '系统管理员',
  SALES: '销售人员',
  PURCHASE: '采购人员',
  WAREHOUSE: '仓库人员',
  PRODUCTION: '生产人员',
  FINANCE: '财务人员',
}

const auth = useAuthStore()
const statusStore = useSystemStatusStore()
const { gatewayState, gatewayDetail, checkedAt } = storeToRefs(statusStore)
const gatewayMeta = computed(() => stateMeta[gatewayState.value])

function flattenMenus(nodes: MenuNode[]): MenuNode[] {
  return nodes.flatMap((node) => [node, ...flattenMenus(node.children ?? [])])
}

const shortcuts = computed(() =>
  flattenMenus(auth.menus).filter(
    (node) =>
      node.type === 'MENU' &&
      Boolean(node.routePath) &&
      node.code !== 'workspace:menu',
  ),
)

function roleLabel(role: string): string {
  return roleLabels[role] ?? role
}

function retryProfile(): void {
  void (async () => {
    try {
      await auth.ensureProfile(true)
      window.location.reload()
    } catch (error) {
      notifyApiError(error)
    }
  })()
}

onMounted(() => {
  void statusStore.checkGateway()
})
</script>

<template>
  <section class="page">
    <div class="page-heading">
      <div>
        <h1>工作台</h1>
        <p>
          当前用户、角色、权限和菜单均来自后端 <code>/api/auth/me</code>；
          Gateway 就绪状态来自同源 <code>/api/health</code>。本页不生成模拟统计数据。
        </p>
      </div>
      <ElButton
        :loading="gatewayState === 'checking'"
        @click="statusStore.checkGateway()"
      >
        重新检查服务
      </ElButton>
    </div>

    <ApiErrorAlert
      v-if="auth.profileError"
      :error="auth.profileError"
      title="无法加载当前用户与权限"
    >
      <template #actions>
        <ElButton size="small" @click="retryProfile">重试</ElButton>
      </template>
    </ApiErrorAlert>

    <div class="workspace-grid">
      <ElCard class="workspace-card">
        <template #header>
          <div class="card-heading">
            <span>当前用户</span>
            <ElTag v-if="auth.user" type="success" effect="plain">已认证</ElTag>
          </div>
        </template>

        <ElDescriptions :column="1" border>
          <ElDescriptionsItem label="显示名称">
            {{ auth.user?.displayName ?? '尚未加载' }}
          </ElDescriptionsItem>
          <ElDescriptionsItem label="用户名">
            {{ auth.user?.username ?? '-' }}
          </ElDescriptionsItem>
          <ElDescriptionsItem label="用户 ID">
            {{ auth.user?.id ?? '-' }}
          </ElDescriptionsItem>
          <ElDescriptionsItem label="角色">
            <div v-if="auth.roles.length" class="tag-list">
              <ElTag
                v-for="role in auth.roles"
                :key="role"
                size="small"
                type="info"
                effect="plain"
              >
                {{ roleLabel(role) }}
              </ElTag>
            </div>
            <span v-else>-</span>
          </ElDescriptionsItem>
        </ElDescriptions>
      </ElCard>

      <ElCard class="workspace-card">
        <template #header>
          <div class="card-heading">
            <span>服务就绪状态</span>
            <ElTag :type="gatewayMeta.tag" effect="dark">{{ gatewayMeta.label }}</ElTag>
          </div>
        </template>

        <p class="status-detail">{{ gatewayDetail }}</p>
        <ElDescriptions :column="1" border>
          <ElDescriptionsItem label="检查路径">同源 /api/health</ElDescriptionsItem>
          <ElDescriptionsItem label="最近检查">
            {{ checkedAt ?? '尚未检查' }}
          </ElDescriptionsItem>
          <ElDescriptionsItem label="权限来源">
            {{ auth.authorities.length }} 项权限，{{ auth.menus.length }} 个顶层菜单节点
          </ElDescriptionsItem>
        </ElDescriptions>
      </ElCard>
    </div>

    <ElCard v-if="shortcuts.length" class="workspace-card">
      <template #header>
        <span>可访问模块</span>
      </template>
      <div class="shortcut-grid">
        <RouterLink
          v-for="item in shortcuts"
          :key="item.code"
          class="shortcut-card"
          :to="item.routePath ?? '/workspace'"
        >
          <span class="shortcut-name">{{ item.name }}</span>
          <span class="shortcut-code">{{ item.code }}</span>
        </RouterLink>
      </div>
    </ElCard>

    <ElCard class="workspace-card">
      <template #header>
        <span>权限说明</span>
      </template>
      <p class="muted-text">
        页面路由和按钮共用当前用户的后端权限集合；隐藏按钮只改善体验，接口仍由后端独立鉴权。
        如遇 403，请使用管理员账号调整角色权限后重新登录。
      </p>
      <p class="muted-text">
        中间件学习入口保留在
        <RouterLink class="text-link" to="/demos">/demos</RouterLink>；该页不代表组件健康。
        生产订单与业务看板已作为独立菜单接入，是否能进入取决于当前账号的后端权限。
      </p>
    </ElCard>
  </section>
</template>
