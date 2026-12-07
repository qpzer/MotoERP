<script setup lang="ts">
import { computed, onMounted, reactive, ref, watch } from 'vue'
import {
  ElButton,
  ElCard,
  ElInput,
  ElInputNumber,
  ElOption,
  ElPagination,
  ElSelect,
  ElTabPane,
  ElTable,
  ElTableColumn,
  ElTabs,
  ElTag,
} from 'element-plus'
import { toApiError, type ApiError } from '../api/errors'
import {
  getStockSummary,
  listLedgers,
  listReservations,
  listStocks,
  type LedgerRecord,
  type ReservationRecord,
  type StockRecord,
  type StockSummary,
} from '../api/inventory'
import ApiErrorAlert from '../components/ApiErrorAlert.vue'
import RemoteEntitySelect from '../components/selects/RemoteEntitySelect.vue'
import { useAuthStore } from '../stores/auth'
import {
  formatDateTime,
  formatDelta,
  formatQuantity,
} from '../utils/format'
import { notifyApiError } from '../utils/notify'
import {
  bizTypeLabel,
  movementTypeLabel,
  movementTypeOptions,
  ownerTypeLabel,
  reservationStatusLabel,
  reservationStatusType,
} from '../utils/status'

const auth = useAuthStore()
const canReadItems = computed(() => auth.hasAuthority('inventory:item:read'))
const canReadWarehouses = computed(() =>
  auth.hasAuthority('inventory:warehouse:read'),
)

const activeTab = ref('stocks')

const summary = ref<StockSummary | null>(null)
const summaryLoading = ref(false)
const summaryError = ref<ApiError | null>(null)

const stockQuery = reactive({
  page: 1,
  size: 10,
  itemId: null as number | null,
  warehouseId: null as number | null,
  keyword: '',
  sort: 'updatedAt,desc',
})
const stockRows = ref<StockRecord[]>([])
const stockTotal = ref(0)
const stockLoading = ref(false)
const stockError = ref<ApiError | null>(null)
const stockLoaded = ref(false)

const reservationQuery = reactive({
  page: 1,
  size: 10,
  requestId: '',
  ownerType: '',
  ownerId: null as number | null,
  itemId: null as number | null,
  warehouseId: null as number | null,
  status: '',
})
const reservationRows = ref<ReservationRecord[]>([])
const reservationTotal = ref(0)
const reservationLoading = ref(false)
const reservationError = ref<ApiError | null>(null)
const reservationLoaded = ref(false)

const ledgerQuery = reactive({
  page: 1,
  size: 10,
  requestId: '',
  movementType: '',
  bizType: '',
  bizId: null as number | null,
  itemId: null as number | null,
  warehouseId: null as number | null,
})
const ledgerRows = ref<LedgerRecord[]>([])
const ledgerTotal = ref(0)
const ledgerLoading = ref(false)
const ledgerError = ref<ApiError | null>(null)
const ledgerLoaded = ref(false)

const stockSortOptions = [
  { label: '更新时间（新→旧）', value: 'updatedAt,desc' },
  { label: '更新时间（旧→新）', value: 'updatedAt,asc' },
]

const ownerTypeOptions = [
  { label: '销售订单', value: 'SALES_ORDER' },
  { label: '生产订单', value: 'MANUFACTURING_ORDER' },
]

const reservationStatusOptions = [
  { label: '已预占', value: 'RESERVED' },
  { label: '已消耗', value: 'CONSUMED' },
  { label: '已释放', value: 'RELEASED' },
]

const movementOptions = movementTypeOptions()

onMounted(() => {
  void loadSummary()
  void loadStocks()
})

watch(activeTab, (tab) => {
  if (tab === 'reservations' && !reservationLoaded.value) {
    void loadReservations()
  }
  if (tab === 'ledgers' && !ledgerLoaded.value) {
    void loadLedgers()
  }
})

async function loadSummary(): Promise<void> {
  summaryLoading.value = true
  summaryError.value = null
  try {
    summary.value = await getStockSummary()
  } catch (error) {
    summaryError.value = toApiError(error)
    notifyApiError(error)
  } finally {
    summaryLoading.value = false
  }
}

async function loadStocks(): Promise<void> {
  stockLoading.value = true
  stockError.value = null
  try {
    const result = await listStocks({
      page: stockQuery.page,
      size: stockQuery.size,
      itemId: stockQuery.itemId,
      warehouseId: stockQuery.warehouseId,
      keyword: stockQuery.keyword,
      sort: stockQuery.sort,
    })
    stockRows.value = result.content
    stockTotal.value = result.total
    stockLoaded.value = true
  } catch (error) {
    stockError.value = toApiError(error)
    notifyApiError(error)
  } finally {
    stockLoading.value = false
  }
}

function searchStocks(): void {
  stockQuery.page = 1
  void loadStocks()
}

function resetStocks(): void {
  stockQuery.page = 1
  stockQuery.itemId = null
  stockQuery.warehouseId = null
  stockQuery.keyword = ''
  stockQuery.sort = stockSortOptions[0].value
  void loadStocks()
}

function stockCurrentChange(): void {
  void loadStocks()
}

function stockSizeChange(): void {
  stockQuery.page = 1
  void loadStocks()
}

async function loadReservations(): Promise<void> {
  reservationLoading.value = true
  reservationError.value = null
  try {
    const result = await listReservations({
      page: reservationQuery.page,
      size: reservationQuery.size,
      requestId: reservationQuery.requestId,
      ownerType: reservationQuery.ownerType,
      ownerId: reservationQuery.ownerId,
      itemId: reservationQuery.itemId,
      warehouseId: reservationQuery.warehouseId,
      status: reservationQuery.status,
    })
    reservationRows.value = result.content
    reservationTotal.value = result.total
    reservationLoaded.value = true
  } catch (error) {
    reservationError.value = toApiError(error)
    notifyApiError(error)
  } finally {
    reservationLoading.value = false
  }
}

function searchReservations(): void {
  reservationQuery.page = 1
  void loadReservations()
}

function resetReservations(): void {
  reservationQuery.page = 1
  reservationQuery.requestId = ''
  reservationQuery.ownerType = ''
  reservationQuery.ownerId = null
  reservationQuery.itemId = null
  reservationQuery.warehouseId = null
  reservationQuery.status = ''
  void loadReservations()
}

function reservationCurrentChange(): void {
  void loadReservations()
}

function reservationSizeChange(): void {
  reservationQuery.page = 1
  void loadReservations()
}

async function loadLedgers(): Promise<void> {
  ledgerLoading.value = true
  ledgerError.value = null
  try {
    const result = await listLedgers({
      page: ledgerQuery.page,
      size: ledgerQuery.size,
      requestId: ledgerQuery.requestId,
      movementType: ledgerQuery.movementType,
      bizType: ledgerQuery.bizType,
      bizId: ledgerQuery.bizId,
      itemId: ledgerQuery.itemId,
      warehouseId: ledgerQuery.warehouseId,
    })
    ledgerRows.value = result.content
    ledgerTotal.value = result.total
    ledgerLoaded.value = true
  } catch (error) {
    ledgerError.value = toApiError(error)
    notifyApiError(error)
  } finally {
    ledgerLoading.value = false
  }
}

function searchLedgers(): void {
  ledgerQuery.page = 1
  void loadLedgers()
}

function resetLedgers(): void {
  ledgerQuery.page = 1
  ledgerQuery.requestId = ''
  ledgerQuery.movementType = ''
  ledgerQuery.bizType = ''
  ledgerQuery.bizId = null
  ledgerQuery.itemId = null
  ledgerQuery.warehouseId = null
  void loadLedgers()
}

function ledgerCurrentChange(): void {
  void loadLedgers()
}

function ledgerSizeChange(): void {
  ledgerQuery.page = 1
  void loadLedgers()
}

function itemLabel(
  code: string | null | undefined,
  name: string | null | undefined,
  id: number,
): string {
  if (code && name && code !== name) {
    return `${code} · ${name}`
  }
  return name ?? code ?? `#${id}`
}

function warehouseLabel(
  code: string | null | undefined,
  name: string | null | undefined,
  id: number,
): string {
  if (code && name && code !== name) {
    return `${code} · ${name}`
  }
  return name ?? code ?? `#${id}`
}

function availableQuantity(value: unknown): number {
  const row = value as StockRecord
  if (typeof row.availableQty === 'number') {
    return row.availableQty
  }
  return Number(row.onHandQty) - Number(row.reservedQty)
}

function deltaClass(value: number): string {
  if (value > 0) {
    return 'delta-positive'
  }
  if (value < 0) {
    return 'delta-negative'
  }
  return ''
}
</script>

<template>
  <section class="page">
    <div class="page-heading">
      <div>
        <h1>库存查询</h1>
        <p>
          库存余额、预占记录和库存流水全部来自库存服务真实分页接口。
          本页不提供任何公开的库存增减入口。
        </p>
      </div>
      <ElButton :loading="summaryLoading" @click="loadSummary">刷新汇总</ElButton>
    </div>

    <ElCard class="data-card">
      <template #header>
        <div class="card-heading">
          <span>库存汇总</span>
          <span class="muted-text">全局口径，不在前端计算</span>
        </div>
      </template>
      <ApiErrorAlert
        v-if="summaryError"
        :error="summaryError"
        title="库存汇总加载失败"
      >
        <template #actions>
          <ElButton size="small" :loading="summaryLoading" @click="loadSummary">
            重试
          </ElButton>
        </template>
      </ApiErrorAlert>
      <div v-else v-loading="summaryLoading" class="summary-grid">
        <div class="summary-card">
          <span class="summary-label">在手量</span>
          <span class="summary-value">
            {{ summary ? formatQuantity(summary.onHandQty) : '-' }}
          </span>
        </div>
        <div class="summary-card">
          <span class="summary-label">预占量</span>
          <span class="summary-value">
            {{ summary ? formatQuantity(summary.reservedQty) : '-' }}
          </span>
        </div>
        <div class="summary-card">
          <span class="summary-label">可用量</span>
          <span class="summary-value">
            {{ summary ? formatQuantity(summary.availableQty) : '-' }}
          </span>
        </div>
      </div>
    </ElCard>

    <ElCard class="data-card tabs-card">
      <ElTabs v-model="activeTab">
        <ElTabPane label="库存余额" name="stocks">
          <div class="toolbar">
            <div class="toolbar-fields">
              <RemoteEntitySelect
                v-if="canReadItems"
                v-model="stockQuery.itemId"
                entity="item"
                placeholder="全部产品"
                class="filter-select-wide"
              />
              <ElInputNumber
                v-else
                v-model="stockQuery.itemId"
                class="filter-number"
                :min="1"
                :step="1"
                :precision="0"
                :controls="false"
                placeholder="itemId"
              />
              <RemoteEntitySelect
                v-if="canReadWarehouses"
                v-model="stockQuery.warehouseId"
                entity="warehouse"
                placeholder="全部仓库"
                class="filter-select-wide"
              />
              <ElInputNumber
                v-else
                v-model="stockQuery.warehouseId"
                class="filter-number"
                :min="1"
                :step="1"
                :precision="0"
                :controls="false"
                placeholder="warehouseId"
              />
              <ElInput
                v-model="stockQuery.keyword"
                class="keyword-input"
                clearable
                placeholder="搜索产品/仓库编码或名称"
                @keyup.enter="searchStocks"
              />
              <ElSelect v-model="stockQuery.sort" class="sort-select" @change="searchStocks">
                <ElOption
                  v-for="option in stockSortOptions"
                  :key="option.value"
                  :label="option.label"
                  :value="option.value"
                />
              </ElSelect>
            </div>
            <div class="toolbar-actions">
              <ElButton type="primary" plain :loading="stockLoading" @click="searchStocks">
                查询
              </ElButton>
              <ElButton :disabled="stockLoading" @click="resetStocks">重置</ElButton>
            </div>
          </div>

          <ApiErrorAlert v-if="stockError" :error="stockError" title="库存余额加载失败">
            <template #actions>
              <ElButton size="small" @click="loadStocks">重试</ElButton>
            </template>
          </ApiErrorAlert>

          <ElTable
            v-loading="stockLoading"
            :data="stockRows"
            :empty-text="stockError ? '库存加载失败' : stockLoaded ? '暂无库存数据' : '正在加载库存'"
            class="data-table"
          >
            <ElTableColumn label="产品" min-width="220">
              <template #default="{ row }">
                <div class="stacked-cell">
                  <code>{{ row.itemCode ?? `#${row.itemId}` }}</code>
                  <span>{{ row.itemName ?? '-' }}</span>
                </div>
              </template>
            </ElTableColumn>
            <ElTableColumn label="仓库" min-width="190">
              <template #default="{ row }">
                <div class="stacked-cell">
                  <code>{{ row.warehouseCode ?? `#${row.warehouseId}` }}</code>
                  <span>{{ row.warehouseName ?? '-' }}</span>
                </div>
              </template>
            </ElTableColumn>
            <ElTableColumn label="单位" width="80">
              <template #default="{ row }">{{ row.unit ?? '-' }}</template>
            </ElTableColumn>
            <ElTableColumn label="在手量" width="120">
              <template #default="{ row }">{{ formatQuantity(row.onHandQty) }}</template>
            </ElTableColumn>
            <ElTableColumn label="预占量" width="120">
              <template #default="{ row }">{{ formatQuantity(row.reservedQty) }}</template>
            </ElTableColumn>
            <ElTableColumn label="可用量" width="120">
              <template #default="{ row }">{{ formatQuantity(availableQuantity(row)) }}</template>
            </ElTableColumn>
            <ElTableColumn prop="version" label="版本" width="80" />
            <ElTableColumn label="更新时间" width="175">
              <template #default="{ row }">{{ formatDateTime(row.updatedAt) }}</template>
            </ElTableColumn>
          </ElTable>

          <div v-if="stockTotal > 0" class="pagination-row">
            <ElPagination
              v-model:current-page="stockQuery.page"
              v-model:page-size="stockQuery.size"
              :page-sizes="[10, 20, 50]"
              :total="stockTotal"
              layout="total, sizes, prev, pager, next"
              @current-change="stockCurrentChange"
              @size-change="stockSizeChange"
            />
          </div>
        </ElTabPane>

        <ElTabPane label="预占记录" name="reservations" lazy>
          <div class="toolbar">
            <div class="toolbar-fields">
              <ElInput
                v-model="reservationQuery.requestId"
                class="keyword-input"
                clearable
                placeholder="requestId"
                @keyup.enter="searchReservations"
              />
              <ElSelect
                v-model="reservationQuery.ownerType"
                class="filter-select"
                clearable
                placeholder="来源类型"
              >
                <ElOption
                  v-for="option in ownerTypeOptions"
                  :key="option.value"
                  :label="option.label"
                  :value="option.value"
                />
              </ElSelect>
              <ElInputNumber
                v-model="reservationQuery.ownerId"
                class="filter-number"
                :min="1"
                :step="1"
                :precision="0"
                :controls="false"
                placeholder="ownerId"
              />
              <RemoteEntitySelect
                v-if="canReadItems"
                v-model="reservationQuery.itemId"
                entity="item"
                placeholder="全部产品"
                class="filter-select-wide"
              />
              <ElInputNumber
                v-else
                v-model="reservationQuery.itemId"
                class="filter-number"
                :min="1"
                :step="1"
                :precision="0"
                :controls="false"
                placeholder="itemId"
              />
              <RemoteEntitySelect
                v-if="canReadWarehouses"
                v-model="reservationQuery.warehouseId"
                entity="warehouse"
                placeholder="全部仓库"
                class="filter-select-wide"
              />
              <ElInputNumber
                v-else
                v-model="reservationQuery.warehouseId"
                class="filter-number"
                :min="1"
                :step="1"
                :precision="0"
                :controls="false"
                placeholder="warehouseId"
              />
              <ElSelect
                v-model="reservationQuery.status"
                class="filter-select"
                clearable
                placeholder="全部状态"
              >
                <ElOption
                  v-for="option in reservationStatusOptions"
                  :key="option.value"
                  :label="option.label"
                  :value="option.value"
                />
              </ElSelect>
            </div>
            <div class="toolbar-actions">
              <ElButton
                type="primary"
                plain
                :loading="reservationLoading"
                @click="searchReservations"
              >
                查询
              </ElButton>
              <ElButton :disabled="reservationLoading" @click="resetReservations">
                重置
              </ElButton>
            </div>
          </div>

          <ApiErrorAlert
            v-if="reservationError"
            :error="reservationError"
            title="预占记录加载失败"
          >
            <template #actions>
              <ElButton size="small" @click="loadReservations">重试</ElButton>
            </template>
          </ApiErrorAlert>

          <ElTable
            v-loading="reservationLoading"
            :data="reservationRows"
            row-key="id"
            :empty-text="reservationError ? '预占记录加载失败' : reservationLoaded ? '暂无预占记录' : '正在加载预占记录'"
            class="data-table"
          >
            <ElTableColumn prop="requestId" label="requestId" min-width="190" show-overflow-tooltip />
            <ElTableColumn label="来源" min-width="160">
              <template #default="{ row }">
                {{ ownerTypeLabel(row.ownerType) }} #{{ row.ownerId }}
              </template>
            </ElTableColumn>
            <ElTableColumn label="来源行 ID" width="110">
              <template #default="{ row }">{{ row.ownerLineId ?? '-' }}</template>
            </ElTableColumn>
            <ElTableColumn label="产品" min-width="190">
              <template #default="{ row }">
                {{ itemLabel(row.itemCode, row.itemName, row.itemId) }}
              </template>
            </ElTableColumn>
            <ElTableColumn label="仓库" min-width="170">
              <template #default="{ row }">
                {{ warehouseLabel(row.warehouseCode, row.warehouseName, row.warehouseId) }}
              </template>
            </ElTableColumn>
            <ElTableColumn label="数量" width="120">
              <template #default="{ row }">{{ formatQuantity(row.quantity) }}</template>
            </ElTableColumn>
            <ElTableColumn label="状态" width="100">
              <template #default="{ row }">
                <ElTag :type="reservationStatusType(row.status)" effect="plain">
                  {{ reservationStatusLabel(row.status) }}
                </ElTag>
              </template>
            </ElTableColumn>
            <ElTableColumn label="创建时间" width="175">
              <template #default="{ row }">{{ formatDateTime(row.createdAt) }}</template>
            </ElTableColumn>
          </ElTable>

          <div v-if="reservationTotal > 0" class="pagination-row">
            <ElPagination
              v-model:current-page="reservationQuery.page"
              v-model:page-size="reservationQuery.size"
              :page-sizes="[10, 20, 50]"
              :total="reservationTotal"
              layout="total, sizes, prev, pager, next"
              @current-change="reservationCurrentChange"
              @size-change="reservationSizeChange"
            />
          </div>
        </ElTabPane>

        <ElTabPane label="库存流水" name="ledgers" lazy>
          <div class="toolbar">
            <div class="toolbar-fields">
              <ElInput
                v-model="ledgerQuery.requestId"
                class="keyword-input"
                clearable
                placeholder="requestId"
                @keyup.enter="searchLedgers"
              />
              <ElSelect
                v-model="ledgerQuery.movementType"
                class="filter-select-wide"
                clearable
                placeholder="变动类型"
              >
                <ElOption
                  v-for="option in movementOptions"
                  :key="option.value"
                  :label="option.label"
                  :value="option.value"
                />
              </ElSelect>
              <ElInput
                v-model="ledgerQuery.bizType"
                class="filter-select"
                clearable
                placeholder="bizType"
              />
              <ElInputNumber
                v-model="ledgerQuery.bizId"
                class="filter-number"
                :min="1"
                :step="1"
                :precision="0"
                :controls="false"
                placeholder="bizId"
              />
              <RemoteEntitySelect
                v-if="canReadItems"
                v-model="ledgerQuery.itemId"
                entity="item"
                placeholder="全部产品"
                class="filter-select-wide"
              />
              <ElInputNumber
                v-else
                v-model="ledgerQuery.itemId"
                class="filter-number"
                :min="1"
                :step="1"
                :precision="0"
                :controls="false"
                placeholder="itemId"
              />
              <RemoteEntitySelect
                v-if="canReadWarehouses"
                v-model="ledgerQuery.warehouseId"
                entity="warehouse"
                placeholder="全部仓库"
                class="filter-select-wide"
              />
              <ElInputNumber
                v-else
                v-model="ledgerQuery.warehouseId"
                class="filter-number"
                :min="1"
                :step="1"
                :precision="0"
                :controls="false"
                placeholder="warehouseId"
              />
            </div>
            <div class="toolbar-actions">
              <ElButton type="primary" plain :loading="ledgerLoading" @click="searchLedgers">
                查询
              </ElButton>
              <ElButton :disabled="ledgerLoading" @click="resetLedgers">重置</ElButton>
            </div>
          </div>

          <ApiErrorAlert v-if="ledgerError" :error="ledgerError" title="库存流水加载失败">
            <template #actions>
              <ElButton size="small" @click="loadLedgers">重试</ElButton>
            </template>
          </ApiErrorAlert>

          <ElTable
            v-loading="ledgerLoading"
            :data="ledgerRows"
            row-key="id"
            :empty-text="ledgerError ? '库存流水加载失败' : ledgerLoaded ? '暂无库存流水' : '正在加载库存流水'"
            class="data-table"
          >
            <ElTableColumn label="流水号" min-width="160">
              <template #default="{ row }">
                <code>{{ row.movementNo ?? `#${row.id ?? '-'}` }}</code>
              </template>
            </ElTableColumn>
            <ElTableColumn label="变动类型" width="120">
              <template #default="{ row }">{{ movementTypeLabel(row.movementType) }}</template>
            </ElTableColumn>
            <ElTableColumn prop="requestId" label="requestId" min-width="180" show-overflow-tooltip />
            <ElTableColumn label="来源业务" min-width="150">
              <template #default="{ row }">
                {{ bizTypeLabel(row.bizType) }} #{{ row.bizId }}
              </template>
            </ElTableColumn>
            <ElTableColumn label="产品" min-width="180">
              <template #default="{ row }">
                {{ itemLabel(row.itemCode, row.itemName, row.itemId) }}
              </template>
            </ElTableColumn>
            <ElTableColumn label="仓库" min-width="160">
              <template #default="{ row }">
                {{ warehouseLabel(row.warehouseCode, row.warehouseName, row.warehouseId) }}
              </template>
            </ElTableColumn>
            <ElTableColumn label="在手变化" width="130">
              <template #default="{ row }">
                <span :class="deltaClass(Number(row.onHandDelta))">
                  {{ formatDelta(row.onHandDelta) }}
                </span>
              </template>
            </ElTableColumn>
            <ElTableColumn label="预占变化" width="130">
              <template #default="{ row }">
                <span :class="deltaClass(Number(row.reservedDelta))">
                  {{ formatDelta(row.reservedDelta) }}
                </span>
              </template>
            </ElTableColumn>
            <ElTableColumn label="发生时间" width="175">
              <template #default="{ row }">{{ formatDateTime(row.occurredAt) }}</template>
            </ElTableColumn>
          </ElTable>

          <div v-if="ledgerTotal > 0" class="pagination-row">
            <ElPagination
              v-model:current-page="ledgerQuery.page"
              v-model:page-size="ledgerQuery.size"
              :page-sizes="[10, 20, 50]"
              :total="ledgerTotal"
              layout="total, sizes, prev, pager, next"
              @current-change="ledgerCurrentChange"
              @size-change="ledgerSizeChange"
            />
          </div>
        </ElTabPane>
      </ElTabs>
    </ElCard>
  </section>
</template>
