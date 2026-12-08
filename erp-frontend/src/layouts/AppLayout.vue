<script setup lang="ts">
import { computed, ref, watch } from 'vue'
import { RouterView, useRoute, useRouter } from 'vue-router'
import { ElButton, ElDrawer, ElMessage, ElMessageBox, ElTag } from 'element-plus'
import AppMenu from '../components/AppMenu.vue'
import ApiErrorAlert from '../components/ApiErrorAlert.vue'
import { useAuthStore } from '../stores/auth'
import { useErrorStore } from '../stores/error'
import { notifyApiError } from '../utils/notify'

const route = useRoute()
const router = useRouter()
const auth = useAuthStore()
const errorStore = useErrorStore()
const drawerOpen = ref(false)

watch(
  () => route.fullPath,
  () => {
    errorStore.clear()
  },
)

const pageTitle = computed(() => route.meta.title ?? 'MotoERP')
const roleTags = computed(() => auth.roles.slice(0, 4))

async function handleLogout(): Promise<void> {
  try {
    await ElMessageBox.confirm('确认退出当前账号？', '退出登录', {
      confirmButtonText: '退出',
      cancelButtonText: '取消',
      type: 'warning',
    })
  } catch {
    return
  }

  try {
    await auth.logout()
    ElMessage.success('已退出登录')
  } catch (error) {
    notifyApiError(error)
  } finally {
    errorStore.clear()
    await router.replace({ name: 'login' })
  }
}

function retryProfile(): void {
  void (async () => {
    try {
      await auth.ensureProfile(true)
      router.go(0)
    } catch (error) {
      notifyApiError(error)
    }
  })()
}
</script>

<template>
  <div class="app-shell">
    <aside class="app-sidebar">
      <div class="brand-block">
        <span class="brand-name">MotoERP</span>
        <span class="brand-caption">轻量 ERP · 生产与业务看板</span>
      </div>
      <div class="sidebar-scroll">
        <AppMenu :menus="auth.menus" />
      </div>
      <div class="sidebar-footer">菜单与权限来自 /api/auth/me</div>
    </aside>

    <div class="app-workspace">
      <header class="app-topbar">
        <div class="topbar-left">
          <ElButton class="menu-toggle" text @click="drawerOpen = true">菜单</ElButton>
          <div>
            <div class="topbar-title">{{ pageTitle }}</div>
            <div class="topbar-caption">MotoERP 管理界面</div>
          </div>
        </div>

        <div class="topbar-user">
          <div class="user-meta">
            <span class="user-name">{{ auth.user?.displayName ?? '未加载用户' }}</span>
            <span class="user-account">
              {{ auth.user ? `@${auth.user.username}` : '权限信息不可用' }}
            </span>
          </div>
          <ElTag
            v-for="role in roleTags"
            :key="role"
            size="small"
            type="info"
            effect="plain"
          >
            {{ role }}
          </ElTag>
          <ElButton text :disabled="!auth.token" @click="handleLogout">退出</ElButton>
        </div>
      </header>

      <div class="global-notices">
        <ApiErrorAlert
          v-if="auth.profileError"
          :error="auth.profileError"
          title="无法加载当前用户与菜单"
        >
          <template #actions>
            <ElButton size="small" @click="retryProfile">重试</ElButton>
          </template>
        </ApiErrorAlert>

        <ApiErrorAlert
          v-if="errorStore.lastError"
          :error="errorStore.lastError"
          title="最近一次请求未完成"
          closable
          @close="errorStore.clear()"
        />
      </div>

      <main class="app-main">
        <RouterView />
      </main>

      <footer class="app-footer">
        <span>Vue 3 + TypeScript + Vite</span>
        <span>API 经同源 /api 转发；令牌仅保存在当前标签页 sessionStorage</span>
      </footer>
    </div>

    <ElDrawer
      v-model="drawerOpen"
      direction="ltr"
      size="270px"
      :with-header="false"
      class="mobile-menu-drawer"
    >
      <div class="brand-block drawer-brand">
        <span class="brand-name">MotoERP</span>
        <span class="brand-caption">轻量 ERP · 生产与业务看板</span>
      </div>
      <AppMenu :menus="auth.menus" @navigate="drawerOpen = false" />
    </ElDrawer>
  </div>
</template>
