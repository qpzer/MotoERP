import { createRouter, createWebHistory } from 'vue-router'
import type { RouteRecordRaw } from 'vue-router'
import { toApiError } from '../api/errors'
import { useAuthStore } from '../stores/auth'

const routes: RouteRecordRaw[] = [
  {
    path: '/login',
    name: 'login',
    component: () => import('../views/LoginView.vue'),
    meta: { public: true, title: '登录' },
  },
  {
    path: '/',
    component: () => import('../layouts/AppLayout.vue'),
    children: [
      {
        path: '',
        redirect: '/workspace',
      },
      {
        path: 'workspace',
        name: 'workspace',
        component: () => import('../views/WorkspaceView.vue'),
        meta: { title: '工作台' },
      },
      {
        path: 'dashboard',
        name: 'dashboard',
        component: () => import('../views/DashboardView.vue'),
        meta: { title: '业务看板', permission: 'dashboard:read' },
      },
      {
        path: 'users',
        name: 'users',
        component: () => import('../views/UsersView.vue'),
        meta: { title: '用户管理', permission: 'system:user:read' },
      },
      {
        path: 'roles',
        name: 'roles',
        component: () => import('../views/RolesView.vue'),
        meta: { title: '角色权限', permission: 'system:role:read' },
      },
      {
        path: 'customers',
        name: 'customers',
        component: () => import('../views/CustomersView.vue'),
        meta: { title: '客户管理', permission: 'crm:customer:read' },
      },
      {
        path: 'suppliers',
        name: 'suppliers',
        component: () => import('../views/SuppliersView.vue'),
        meta: { title: '供应商管理', permission: 'purchase:supplier:read' },
      },
      {
        path: 'purchase-orders',
        name: 'purchase-orders',
        component: () => import('../views/PurchaseOrdersView.vue'),
        meta: { title: '采购订单', permission: 'purchase:order:read' },
      },
      {
        path: 'items',
        name: 'items',
        component: () => import('../views/ItemsView.vue'),
        meta: { title: '产品资料', permission: 'inventory:item:read' },
      },
      {
        path: 'warehouses',
        name: 'warehouses',
        component: () => import('../views/WarehousesView.vue'),
        meta: { title: '仓库资料', permission: 'inventory:warehouse:read' },
      },
      {
        path: 'boms',
        name: 'boms',
        component: () => import('../views/BomsView.vue'),
        meta: { title: 'BOM 管理', permission: 'mes:bom:read' },
      },
      {
        path: 'production-orders',
        name: 'production-orders',
        component: () => import('../views/ProductionOrdersView.vue'),
        meta: { title: '生产订单', permission: 'mes:order:read' },
      },
      {
        path: 'contacts',
        name: 'contacts',
        component: () => import('../views/ContactsView.vue'),
        meta: { title: '联系人管理', permission: 'crm:contact:read' },
      },
      {
        path: 'opportunities',
        name: 'opportunities',
        component: () => import('../views/OpportunitiesView.vue'),
        meta: { title: '商机管理', permission: 'crm:opportunity:read' },
      },
      {
        path: 'follow-ups',
        name: 'follow-ups',
        component: () => import('../views/FollowUpsView.vue'),
        meta: { title: '客户跟进', permission: 'crm:follow-up:read' },
      },
      {
        path: 'sales-orders',
        name: 'sales-orders',
        component: () => import('../views/SalesOrdersView.vue'),
        meta: { title: '销售订单', permission: 'sales:order:read' },
      },
      {
        path: 'stocks',
        name: 'stocks',
        component: () => import('../views/StocksView.vue'),
        meta: { title: '库存查询', permission: 'inventory:stock:read' },
      },
      {
        path: 'finance',
        name: 'finance',
        component: () => import('../views/FinanceView.vue'),
        meta: { title: '财务', permission: 'finance:read' },
      },
      {
        path: 'demos',
        name: 'middleware-demos',
        component: () => import('../views/DemosView.vue'),
        meta: { title: '中间件学习演示' },
      },
      {
        path: '403',
        name: 'forbidden',
        component: () => import('../views/ForbiddenView.vue'),
        meta: { title: '无访问权限' },
      },
      {
        path: '404',
        name: 'not-found',
        component: () => import('../views/NotFoundView.vue'),
        meta: { title: '页面不存在' },
      },
    ],
  },
  {
    path: '/:pathMatch(.*)*',
    redirect: '/404',
  },
]

const router = createRouter({
  history: createWebHistory(import.meta.env.BASE_URL),
  routes,
})

router.beforeEach(async (to) => {
  const auth = useAuthStore()

  if (to.meta.public) {
    if (to.name === 'login' && auth.token) {
      try {
        await auth.ensureProfile()
        return { name: 'workspace' }
      } catch (error) {
        if (toApiError(error).status === 401) {
          auth.clearSession()
        }
      }
    }
    return true
  }

  if (!auth.token) {
    return {
      name: 'login',
      query: { redirect: to.fullPath },
    }
  }

  try {
    await auth.ensureProfile()
  } catch (error) {
    const apiError = toApiError(error)
    if (apiError.status === 401) {
      auth.clearSession()
      return {
        name: 'login',
        query: { redirect: to.fullPath, reason: 'expired' },
      }
    }
    if (to.meta.permission) {
      return { name: 'workspace' }
    }
    return true
  }

  if (to.meta.permission && !auth.hasAuthority(to.meta.permission)) {
    return {
      name: 'forbidden',
      query: { from: to.fullPath },
    }
  }

  return true
})

router.afterEach((to) => {
  document.title = to.meta.title ? `${to.meta.title} · MotoERP` : 'MotoERP'
})

export default router
