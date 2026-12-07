<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { ElAlert, ElButton, ElCard } from 'element-plus'
import { getDashboardSummary, type DashboardSummary } from '../api/dashboard'
import { toApiError, type ApiError } from '../api/errors'
import { getStockSummary, type StockSummary } from '../api/inventory'
import ApiErrorAlert from '../components/ApiErrorAlert.vue'
import { useAuthStore } from '../stores/auth'
import { formatMoney, formatQuantity } from '../utils/format'
import { notifyApiError } from '../utils/notify'

const auth = useAuthStore()
const canReadStock = computed(
  () =>
    auth.hasAuthority('inventory:stock:read') ||
    auth.hasAuthority('dashboard:read'),
)

const summary = ref<DashboardSummary | null>(null)
const summaryLoading = ref(false)
const summaryError = ref<ApiError | null>(null)

const stock = ref<StockSummary | null>(null)
const stockLoading = ref(false)
const stockError = ref<ApiError | null>(null)

const refreshing = computed(
  () => summaryLoading.value || (canReadStock.value && stockLoading.value),
)

onMounted(() => {
  const tasks: Promise<void>[] = [loadSummary()]
  if (canReadStock.value) {
    tasks.push(loadStock())
  }
  void Promise.all(tasks)
})

async function loadSummary(): Promise<void> {
  summaryLoading.value = true
  summaryError.value = null
  try {
    summary.value = await getDashboardSummary()
  } catch (error) {
    summaryError.value = toApiError(error)
    notifyApiError(error)
  } finally {
    summaryLoading.value = false
  }
}

async function loadStock(): Promise<void> {
  if (!canReadStock.value) {
    return
  }
  stockLoading.value = true
  stockError.value = null
  try {
    stock.value = await getStockSummary()
  } catch (error) {
    stockError.value = toApiError(error)
    notifyApiError(error)
  } finally {
    stockLoading.value = false
  }
}

function refreshAll(): void {
  const tasks: Promise<void>[] = [loadSummary()]
  if (canReadStock.value) {
    tasks.push(loadStock())
  }
  void Promise.all(tasks)
}
</script>

<template>
  <section class="page">
    <div class="page-heading">
      <div>
        <h1>业务看板</h1>
        <p>
          财务金额来自会计服务的应收应付汇总，库存数量来自库存汇总接口。两部分独立加载、
          独立报错；任一部分失败时不会用 0 或其他模块的数据冒充最新结果。
        </p>
      </div>
      <ElButton :loading="refreshing" @click="refreshAll">刷新数据</ElButton>
    </div>

    <ElCard class="data-card">
      <template #header>
        <div class="card-heading">
          <span>财务金额</span>
          <span class="muted-text">来源：/api/accounting/dashboard/summary</span>
        </div>
      </template>

      <ApiErrorAlert
        v-if="summaryError"
        :error="summaryError"
        title="财务汇总加载失败"
      >
        <template #actions>
          <ElButton size="small" :loading="summaryLoading" @click="loadSummary">重试</ElButton>
        </template>
      </ApiErrorAlert>

      <div v-else v-loading="summaryLoading" class="summary-grid">
        <div class="summary-card">
          <span class="summary-label">销售金额</span>
          <span class="summary-value">
            {{ summary ? formatMoney(summary.salesAmount) : '-' }}
          </span>
          <span class="metric-hint">已完成出库并形成应收的原始金额</span>
        </div>
        <div class="summary-card">
          <span class="summary-label">采购金额</span>
          <span class="summary-value">
            {{ summary ? formatMoney(summary.purchaseAmount) : '-' }}
          </span>
          <span class="metric-hint">已完成入库并形成应付的原始金额</span>
        </div>
        <div class="summary-card">
          <span class="summary-label">应收余额</span>
          <span class="summary-value">
            {{ summary ? formatMoney(summary.receivableBalance) : '-' }}
          </span>
          <span class="metric-hint">应收原始金额减去已核销金额</span>
        </div>
        <div class="summary-card">
          <span class="summary-label">应付余额</span>
          <span class="summary-value">
            {{ summary ? formatMoney(summary.payableBalance) : '-' }}
          </span>
          <span class="metric-hint">应付原始金额减去已核销金额</span>
        </div>
      </div>
    </ElCard>

    <ElCard class="data-card">
      <template #header>
        <div class="card-heading">
          <span>库存数量</span>
          <span class="muted-text">来源：/api/inventory/stocks/summary</span>
        </div>
      </template>

      <ElAlert
        v-if="!canReadStock"
        type="info"
        :closable="false"
        show-icon
        title="当前账号无库存查询权限"
      >
        缺少 inventory:stock:read 或 dashboard:read，本页不会请求库存汇总，也不会把库存显示为 0。
        如需查看，请联系管理员调整角色权限。
      </ElAlert>

      <ApiErrorAlert
        v-else-if="stockError"
        :error="stockError"
        title="库存汇总加载失败"
      >
        <template #actions>
          <ElButton size="small" :loading="stockLoading" @click="loadStock">重试</ElButton>
        </template>
      </ApiErrorAlert>

      <div v-else v-loading="stockLoading" class="summary-grid">
        <div class="summary-card">
          <span class="summary-label">在手量</span>
          <span class="summary-value">
            {{ stock ? formatQuantity(stock.onHandQty) : '-' }}
          </span>
          <span class="metric-hint">跨产品数量的算术合计，不是库存估值</span>
        </div>
        <div class="summary-card">
          <span class="summary-label">预占量</span>
          <span class="summary-value">
            {{ stock ? formatQuantity(stock.reservedQty) : '-' }}
          </span>
          <span class="metric-hint">销售或生产预占但尚未消耗的数量合计</span>
        </div>
        <div class="summary-card">
          <span class="summary-label">可用量</span>
          <span class="summary-value">
            {{ stock ? formatQuantity(stock.availableQty) : '-' }}
          </span>
          <span class="metric-hint">在手量减预占量，按数量口径展示</span>
        </div>
      </div>
    </ElCard>

    <ElCard class="data-card">
      <template #header>
        <span>口径说明</span>
      </template>
      <ul class="metric-notes">
        <li>
          销售金额与采购金额只统计已实际完成销售出库或采购入库、并形成应收或应付的原始金额，
          不是订单签订金额，也不是现金收入或支出。
        </li>
        <li>
          应收余额与应付余额只统计未结清部分；已结清记录贡献 0，多个模块数据不在前端重新累加。
        </li>
        <li>
          库存为不同产品数量的算术合计，不包含成本、库存估值或利润计算；首版不做总账和成本核算。
        </li>
        <li>
          财务与库存两部分请求相互独立，任一失败都保留错误状态和 traceId，等待单独重试。
        </li>
      </ul>
    </ElCard>
  </section>
</template>

<style scoped>
.metric-hint {
  color: var(--erp-muted);
  font-size: 0.76rem;
  line-height: 1.5;
}

.metric-notes {
  margin: 0;
  padding-left: 1.15rem;
  color: var(--erp-muted);
  font-size: 0.84rem;
  line-height: 1.7;
}
</style>
