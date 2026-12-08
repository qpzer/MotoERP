<script setup lang="ts">
import { computed, nextTick, onMounted, reactive, ref } from 'vue'
import {
  ElAlert,
  ElButton,
  ElCard,
  ElCol,
  ElDescriptions,
  ElDescriptionsItem,
  ElDialog,
  ElForm,
  ElFormItem,
  ElInput,
  ElInputNumber,
  ElMessage,
  ElMessageBox,
  ElOption,
  ElPagination,
  ElRow,
  ElSelect,
  ElTable,
  ElTableColumn,
  ElTabPane,
  ElTabs,
  ElTag,
} from 'element-plus'
import type { FormInstance, FormRules } from 'element-plus'
import { listBoms, type BomRecord } from '../api/bom'
import { toApiError, type ApiError } from '../api/errors'
import {
  listLedgers,
  listReservations,
  type LedgerRecord,
  type ReservationRecord,
} from '../api/inventory'
import {
  cancelProductionOrder,
  completeProductionOrder,
  createProductionOrder,
  getProductionOrder,
  issueProductionOrder,
  listProductionOrders,
  releaseProductionOrder,
  updateProductionOrder,
  type ProductionOrderPayload,
  type ProductionOrderRecord,
} from '../api/production'
import ApiErrorAlert from '../components/ApiErrorAlert.vue'
import RemoteEntitySelect from '../components/selects/RemoteEntitySelect.vue'
import type { EntityOption } from '../components/selects/types'
import { useAuthStore } from '../stores/auth'
import {
  formatDateTime,
  formatDelta,
  formatQuantity,
} from '../utils/format'
import {
  createIdempotencyKey,
  shouldRotateIdempotencyKey,
} from '../utils/idempotency'
import { notifyApiError } from '../utils/notify'
import {
  movementTypeLabel,
  productionOrderStatusLabel,
  productionOrderStatusType,
  reservationStatusLabel,
  reservationStatusType,
} from '../utils/status'

type ProductionAction = 'release' | 'cancel' | 'issue' | 'complete'

interface ProductionForm {
  productItemId: number | null
  warehouseId: number | null
  plannedQty: number | null
  bomId: number | null
}

const statusOptions = [
  { label: '草稿', value: 'DRAFT' },
  { label: '已下达', value: 'RELEASED' },
  { label: '生产中', value: 'IN_PROGRESS' },
  { label: '已完成', value: 'COMPLETED' },
  { label: '已取消', value: 'CANCELLED' },
]

const sortOptions = [
  { label: '创建时间（新→旧）', value: 'createdAt,desc' },
  { label: '创建时间（旧→新）', value: 'createdAt,asc' },
  { label: '更新时间（新→旧）', value: 'updatedAt,desc' },
  { label: '单号（升序）', value: 'orderNo,asc' },
  { label: '计划数量（多→少）', value: 'plannedQty,desc' },
  { label: '状态（升序）', value: 'status,asc' },
]

const actionLabels: Record<ProductionAction, string> = {
  release: '下达',
  cancel: '取消',
  issue: '领料',
  complete: '完工',
}

const auth = useAuthStore()
const canWrite = computed(() => auth.hasAuthority('mes:order:write'))
const canReadItems = computed(() => auth.hasAuthority('inventory:item:read'))
const canReadWarehouses = computed(() => auth.hasAuthority('inventory:warehouse:read'))
const canReadStock = computed(() => auth.hasAuthority('inventory:stock:read'))

const rows = ref<ProductionOrderRecord[]>([])
const total = ref(0)
const page = ref(1)
const size = ref(10)
const keyword = ref('')
const statusFilter = ref('')
const productItemId = ref<number | null>(null)
const warehouseId = ref<number | null>(null)
const sort = ref(sortOptions[0].value)
const loading = ref(false)
const loadError = ref<ApiError | null>(null)
const hasLoaded = ref(false)

const dialogVisible = ref(false)
const dialogMode = ref<'create' | 'edit'>('create')
const editing = ref<ProductionOrderRecord | null>(null)
const detailLoadingId = ref<number | null>(null)
const formRef = ref<FormInstance | null>(null)
const form = reactive<ProductionForm>({
  productItemId: null,
  warehouseId: null,
  plannedQty: 1,
  bomId: null,
})
const formError = ref<ApiError | null>(null)
const saving = ref(false)
const saveKey = ref('')

const bomCatalog = ref<BomRecord[]>([])
const bomLoading = ref(false)
const bomError = ref<ApiError | null>(null)
let bomRequestSeq = 0

const detailVisible = ref(false)
const detailRecord = ref<ProductionOrderRecord | null>(null)
const detailTab = ref('materials')

const ledgerRows = ref<LedgerRecord[]>([])
const ledgerTotal = ref(0)
const ledgerLoading = ref(false)
const ledgerError = ref<ApiError | null>(null)

const reservationRows = ref<ReservationRecord[]>([])
const reservationTotal = ref(0)
const reservationLoading = ref(false)
const reservationError = ref<ApiError | null>(null)

const actionLoading = ref<string | null>(null)
const actionKeys = new Map<string, string>()

const dialogTitle = computed(() =>
  dialogMode.value === 'create' ? '新建生产订单' : '编辑生产订单',
)

const productFallback = computed<EntityOption | null>(() =>
  editing.value
    ? {
        id: editing.value.productItemId,
        code: editing.value.productCode,
        name: editing.value.productName,
        unit: editing.value.unit,
      }
    : null,
)

const warehouseFallback = computed<EntityOption | null>(() =>
  editing.value
    ? {
        id: editing.value.warehouseId,
        code: editing.value.warehouseCode ?? `#${editing.value.warehouseId}`,
        name: editing.value.warehouseName ?? null,
      }
    : null,
)

const bomChoices = computed<Array<{ id: number; label: string }>>(() => {
  const choices = bomCatalog.value.map((bom) => ({
    id: bom.id,
    label: `BOM V${bom.bomVersion}（#${bom.id}）`,
  }))
  const target = editing.value
  if (
    target &&
    dialogMode.value === 'edit' &&
    form.productItemId === target.productItemId &&
    !choices.some((choice) => choice.id === target.bomId)
  ) {
    choices.unshift({
      id: target.bomId,
      label: `BOM V${target.bomVersion}（#${target.bomId}，当前已非生效）`,
    })
  }
  return choices
})

const editingBomInactive = computed(() => {
  const target = editing.value
  return Boolean(
    target &&
      dialogMode.value === 'edit' &&
      !bomLoading.value &&
      !bomError.value &&
      form.productItemId === target.productItemId &&
      form.bomId === target.bomId &&
      !bomCatalog.value.some((bom) => bom.id === target.bomId),
  )
})

const detailMaterials = computed(() => detailRecord.value?.materials ?? [])

function validatePlannedQty(
  _rule: unknown,
  value: unknown,
  callback: (error?: Error) => void,
): void {
  const number = Number(value)
  if (!Number.isFinite(number) || number <= 0) {
    callback(new Error('计划数量必须大于 0'))
    return
  }
  callback()
}

const rules: FormRules = {
  productItemId: [{ required: true, message: '请选择产品', trigger: 'change' }],
  warehouseId: [{ required: true, message: '请选择生产仓库', trigger: 'change' }],
  plannedQty: [
    { required: true, message: '请输入计划数量', trigger: 'blur' },
    { validator: validatePlannedQty, trigger: 'blur' },
  ],
  bomId: [{ required: true, message: '请选择生效 BOM', trigger: 'change' }],
}

onMounted(() => {
  void loadOrders()
})

async function loadOrders(): Promise<void> {
  loading.value = true
  loadError.value = null
  try {
    const result = await listProductionOrders({
      page: page.value,
      size: size.value,
      keyword: keyword.value,
      status: statusFilter.value || undefined,
      productItemId: productItemId.value,
      warehouseId: warehouseId.value,
      sort: sort.value,
    })
    rows.value = result.content
    total.value = result.total
    hasLoaded.value = true
  } catch (error) {
    loadError.value = toApiError(error)
    notifyApiError(error)
  } finally {
    loading.value = false
  }
}

function search(): void {
  page.value = 1
  void loadOrders()
}

function resetFilters(): void {
  keyword.value = ''
  statusFilter.value = ''
  productItemId.value = null
  warehouseId.value = null
  sort.value = sortOptions[0].value
  page.value = 1
  void loadOrders()
}

function handleCurrentChange(): void {
  void loadOrders()
}

function handleSizeChange(): void {
  page.value = 1
  void loadOrders()
}

function resetForm(): void {
  bomRequestSeq += 1
  form.productItemId = null
  form.warehouseId = null
  form.plannedQty = 1
  form.bomId = null
  bomCatalog.value = []
  bomError.value = null
  bomLoading.value = false
}

function openCreate(): void {
  dialogMode.value = 'create'
  editing.value = null
  formError.value = null
  resetForm()
  saveKey.value = createIdempotencyKey()
  dialogVisible.value = true
  void nextTick(() => formRef.value?.clearValidate())
}

async function openEdit(row: unknown): Promise<void> {
  const target = row as ProductionOrderRecord
  if (target.status !== 'DRAFT') {
    ElMessage.warning('只有草稿生产订单可以编辑')
    return
  }
  detailLoadingId.value = target.id
  try {
    const detail = await getProductionOrder(target.id)
    if (detail.status !== 'DRAFT') {
      ElMessage.warning('该生产订单已不是草稿状态，不能编辑')
      return
    }
    dialogMode.value = 'edit'
    editing.value = detail
    form.productItemId = detail.productItemId
    form.warehouseId = detail.warehouseId
    form.plannedQty = Number(detail.plannedQty)
    form.bomId = detail.bomId
    bomCatalog.value = []
    bomError.value = null
    formError.value = null
    saveKey.value = createIdempotencyKey()
    dialogVisible.value = true
    void nextTick(() => formRef.value?.clearValidate())
    await loadActiveBoms(detail.productItemId)
  } catch (error) {
    notifyApiError(error)
  } finally {
    detailLoadingId.value = null
  }
}

function handleProductChange(value: number | null): void {
  bomRequestSeq += 1
  bomLoading.value = false
  form.bomId = null
  bomCatalog.value = []
  bomError.value = null
  if (value !== null) {
    void loadActiveBoms(value)
  }
}

async function loadActiveBoms(productId: number): Promise<void> {
  const requestSeq = ++bomRequestSeq
  bomLoading.value = true
  bomError.value = null
  try {
    const result = await listBoms({
      page: 1,
      size: 100,
      status: 'ACTIVE',
    })
    if (requestSeq !== bomRequestSeq || form.productItemId !== productId) {
      return
    }
    bomCatalog.value = result.content.filter(
      (bom) => bom.productItemId === productId && bom.status === 'ACTIVE',
    )
  } catch (error) {
    if (requestSeq === bomRequestSeq && form.productItemId === productId) {
      bomError.value = toApiError(error)
      notifyApiError(error)
    }
  } finally {
    if (requestSeq === bomRequestSeq) {
      bomLoading.value = false
    }
  }
}

function retryBoms(): void {
  if (form.productItemId === null) {
    return
  }
  void loadActiveBoms(form.productItemId)
}

function handleDialogClosed(): void {
  bomRequestSeq += 1
  bomLoading.value = false
  formRef.value?.clearValidate()
  formError.value = null
  bomError.value = null
  bomCatalog.value = []
  saveKey.value = ''
  saving.value = false
  editing.value = null
}

async function submit(): Promise<void> {
  if (saving.value) {
    return
  }
  const formInstance = formRef.value
  if (!formInstance) {
    return
  }
  const valid = await formInstance.validate().catch(() => false)
  if (!valid) {
    return
  }
  if (
    form.productItemId === null ||
    form.warehouseId === null ||
    form.plannedQty === null ||
    form.bomId === null
  ) {
    return
  }
  const payload: ProductionOrderPayload = {
    productItemId: form.productItemId,
    warehouseId: form.warehouseId,
    plannedQty: form.plannedQty,
    bomId: form.bomId,
  }
  if (dialogMode.value === 'edit' && editing.value) {
    payload.version = editing.value.version
  }

  saving.value = true
  formError.value = null
  try {
    if (dialogMode.value === 'create') {
      await createProductionOrder(payload, saveKey.value)
      ElMessage.success('生产订单创建成功')
    } else if (editing.value) {
      await updateProductionOrder(editing.value.id, payload, saveKey.value)
      ElMessage.success('生产订单保存成功')
    }
    saveKey.value = ''
    dialogVisible.value = false
    await loadOrders()
  } catch (error) {
    formError.value = toApiError(error)
    notifyApiError(error)
    if (shouldRotateIdempotencyKey(formError.value)) {
      saveKey.value = createIdempotencyKey()
    }
    if (formError.value.status === 409) {
      await loadOrders()
    }
  } finally {
    saving.value = false
  }
}

async function openDetail(row: unknown): Promise<void> {
  const target = row as ProductionOrderRecord
  detailLoadingId.value = target.id
  try {
    const detail = await getProductionOrder(target.id)
    detailRecord.value = detail
    detailTab.value = 'materials'
    resetInventoryTraces()
    detailVisible.value = true
    if (canReadStock.value) {
      void loadInventoryTraces(detail.id)
    }
  } catch (error) {
    notifyApiError(error)
  } finally {
    detailLoadingId.value = null
  }
}

function resetInventoryTraces(): void {
  ledgerRows.value = []
  ledgerTotal.value = 0
  ledgerError.value = null
  ledgerLoading.value = false
  reservationRows.value = []
  reservationTotal.value = 0
  reservationError.value = null
  reservationLoading.value = false
}

async function loadInventoryTraces(orderId: number): Promise<void> {
  if (!canReadStock.value) {
    return
  }
  await Promise.all([loadOrderLedgers(orderId), loadOrderReservations(orderId)])
}

async function loadOrderLedgers(orderId: number): Promise<void> {
  ledgerLoading.value = true
  ledgerError.value = null
  try {
    const result = await listLedgers({
      page: 1,
      size: 100,
      bizType: 'MANUFACTURING_ORDER',
      bizId: orderId,
    })
    if (detailRecord.value?.id !== orderId) {
      return
    }
    ledgerRows.value = result.content
    ledgerTotal.value = result.total
  } catch (error) {
    if (detailRecord.value?.id === orderId) {
      ledgerError.value = toApiError(error)
    }
    notifyApiError(error)
  } finally {
    if (detailRecord.value?.id === orderId) {
      ledgerLoading.value = false
    }
  }
}

async function loadOrderReservations(orderId: number): Promise<void> {
  reservationLoading.value = true
  reservationError.value = null
  try {
    const result = await listReservations({
      page: 1,
      size: 100,
      ownerType: 'MANUFACTURING_ORDER',
      ownerId: orderId,
    })
    if (detailRecord.value?.id !== orderId) {
      return
    }
    reservationRows.value = result.content
    reservationTotal.value = result.total
  } catch (error) {
    if (detailRecord.value?.id === orderId) {
      reservationError.value = toApiError(error)
    }
    notifyApiError(error)
  } finally {
    if (detailRecord.value?.id === orderId) {
      reservationLoading.value = false
    }
  }
}

function handleDetailClosed(): void {
  detailRecord.value = null
  detailTab.value = 'materials'
  resetInventoryTraces()
}

function actionConfirmMessage(
  target: ProductionOrderRecord,
  action: ProductionAction,
): string {
  if (action === 'release') {
    return `下达生产订单 ${target.orderNo}？系统会按当前生效 BOM 冻结材料快照，并预占所需物料库存；下达后不能回到草稿。`
  }
  if (action === 'cancel') {
    return target.status === 'DRAFT'
      ? `确认取消生产订单 ${target.orderNo}？草稿取消不涉及库存，取消后不能恢复。`
      : `确认取消生产订单 ${target.orderNo}？已预占的物料将被释放，取消后不能恢复。`
  }
  if (action === 'issue') {
    return `确认对生产订单 ${target.orderNo} 执行整单领料？将扣减材料库存并写入库存流水，操作不可撤销。`
  }
  return `确认完成生产订单 ${target.orderNo}？将把计划数量的产成品入库并写入库存流水，完成后不能恢复。`
}

async function changeStatus(row: unknown, action: ProductionAction): Promise<void> {
  const target = row as ProductionOrderRecord
  const actionName = actionLabels[action]
  try {
    await ElMessageBox.confirm(actionConfirmMessage(target, action), `${actionName}生产订单`, {
      confirmButtonText: `确认${actionName}`,
      cancelButtonText: '返回',
      type: 'warning',
    })
  } catch {
    return
  }

  const mapKey = `${action}:${target.id}`
  let key = actionKeys.get(mapKey)
  if (!key) {
    key = createIdempotencyKey()
    actionKeys.set(mapKey, key)
  }

  actionLoading.value = mapKey
  try {
    switch (action) {
      case 'release':
        await releaseProductionOrder(target.id, target.version, key)
        break
      case 'cancel':
        await cancelProductionOrder(target.id, target.version, key)
        break
      case 'issue':
        await issueProductionOrder(target.id, target.version, key)
        break
      case 'complete':
        await completeProductionOrder(target.id, target.version, key)
        break
    }
    actionKeys.delete(mapKey)
    ElMessage.success(`生产订单已${actionName}`)
    await loadOrders()
    await refreshOpenDetail(target.id)
  } catch (error) {
    const apiError = notifyApiError(error)
    if (shouldRotateIdempotencyKey(apiError)) {
      actionKeys.delete(mapKey)
    }
    if (apiError.status !== null) {
      await loadOrders()
      await refreshOpenDetail(target.id)
    }
  } finally {
    actionLoading.value = null
  }
}

async function refreshOpenDetail(orderId: number): Promise<void> {
  if (detailRecord.value?.id !== orderId) {
    return
  }
  try {
    detailRecord.value = await getProductionOrder(orderId)
    await loadInventoryTraces(orderId)
  } catch (error) {
    notifyApiError(error)
  }
}

function orderProductLabel(value: unknown): string {
  const row = value as ProductionOrderRecord
  return `${row.productCode} · ${row.productName}`
}

function orderWarehouseLabel(value: unknown): string {
  const row = value as ProductionOrderRecord
  return row.warehouseCode ?? `#${row.warehouseId}`
}

function materialCount(row: unknown): string {
  const record = row as ProductionOrderRecord
  return Array.isArray(record.materials) ? String(record.materials.length) : '—'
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
        <h1>生产订单</h1>
        <p>
          草稿可选择生效 BOM 并编辑；下达时冻结材料数量快照并预占物料，领料整单扣减库存，
          完工后结束订单。所有状态动作都携带当前版本并写入库存流水，操作前请确认库存影响。
        </p>
      </div>
      <ElButton v-if="canWrite" type="primary" @click="openCreate">新建生产订单</ElButton>
    </div>

    <ElCard class="data-card">
      <div class="toolbar">
        <div class="toolbar-fields">
          <ElInput
            v-model="keyword"
            class="keyword-input"
            clearable
            placeholder="搜索生产单号、产品编码或名称"
            @keyup.enter="search"
          />
          <RemoteEntitySelect
            v-if="canReadItems"
            v-model="productItemId"
            entity="item"
            placeholder="全部产品"
            class="filter-select-wide"
            @change="search"
          />
          <RemoteEntitySelect
            v-if="canReadWarehouses"
            v-model="warehouseId"
            entity="warehouse"
            placeholder="全部仓库"
            class="filter-select-wide"
            @change="search"
          />
          <ElSelect
            v-model="statusFilter"
            class="filter-select"
            placeholder="全部状态"
            @change="search"
          >
            <ElOption label="全部状态" value="" />
            <ElOption
              v-for="option in statusOptions"
              :key="option.value"
              :label="option.label"
              :value="option.value"
            />
          </ElSelect>
          <ElSelect v-model="sort" class="sort-select" @change="search">
            <ElOption
              v-for="option in sortOptions"
              :key="option.value"
              :label="option.label"
              :value="option.value"
            />
          </ElSelect>
        </div>
        <div class="toolbar-actions">
          <ElButton type="primary" plain :loading="loading" @click="search">查询</ElButton>
          <ElButton :disabled="loading" @click="resetFilters">重置</ElButton>
        </div>
      </div>

      <ApiErrorAlert v-if="loadError" :error="loadError" title="生产订单加载失败">
        <template #actions>
          <ElButton size="small" @click="loadOrders">重试</ElButton>
        </template>
      </ApiErrorAlert>

      <ElTable
        v-loading="loading"
        :data="rows"
        row-key="id"
        :empty-text="loadError ? '生产订单加载失败' : hasLoaded ? '暂无生产订单' : '正在加载生产订单'"
        class="data-table"
      >
        <ElTableColumn prop="orderNo" label="生产单号" min-width="180">
          <template #default="{ row }"><code>{{ row.orderNo }}</code></template>
        </ElTableColumn>
        <ElTableColumn label="产品" min-width="210" show-overflow-tooltip>
          <template #default="{ row }">{{ orderProductLabel(row) }}</template>
        </ElTableColumn>
        <ElTableColumn label="仓库" width="120">
          <template #default="{ row }">{{ orderWarehouseLabel(row) }}</template>
        </ElTableColumn>
        <ElTableColumn label="计划数量" width="130">
          <template #default="{ row }">
            {{ formatQuantity(row.plannedQty) }}
            <span class="muted-text">{{ row.unit }}</span>
          </template>
        </ElTableColumn>
        <ElTableColumn label="BOM" width="90">
          <template #default="{ row }">V{{ row.bomVersion }}</template>
        </ElTableColumn>
        <ElTableColumn label="材料行" width="90">
          <template #default="{ row }">{{ materialCount(row) }}</template>
        </ElTableColumn>
        <ElTableColumn label="状态" width="100">
          <template #default="{ row }">
            <ElTag :type="productionOrderStatusType(row.status)" effect="plain">
              {{ productionOrderStatusLabel(row.status) }}
            </ElTag>
          </template>
        </ElTableColumn>
        <ElTableColumn prop="version" label="版本" width="80" />
        <ElTableColumn label="更新时间" width="175">
          <template #default="{ row }">{{ formatDateTime(row.updatedAt) }}</template>
        </ElTableColumn>
        <ElTableColumn label="操作" width="360" fixed="right">
          <template #default="{ row }">
            <ElButton
              link
              type="primary"
              :loading="detailLoadingId === row.id"
              @click="openDetail(row)"
            >
              查看
            </ElButton>
            <ElButton
              v-if="row.status === 'DRAFT' && canWrite"
              link
              type="primary"
              :loading="detailLoadingId === row.id"
              @click="openEdit(row)"
            >
              编辑
            </ElButton>
            <ElButton
              v-if="row.status === 'DRAFT' && canWrite"
              link
              type="success"
              :loading="actionLoading === `release:${row.id}`"
              @click="changeStatus(row, 'release')"
            >
              下达
            </ElButton>
            <ElButton
              v-if="row.status === 'RELEASED' && canWrite"
              link
              type="warning"
              :loading="actionLoading === `issue:${row.id}`"
              @click="changeStatus(row, 'issue')"
            >
              领料
            </ElButton>
            <ElButton
              v-if="row.status === 'IN_PROGRESS' && canWrite"
              link
              type="success"
              :loading="actionLoading === `complete:${row.id}`"
              @click="changeStatus(row, 'complete')"
            >
              完工
            </ElButton>
            <ElButton
              v-if="(row.status === 'DRAFT' || row.status === 'RELEASED') && canWrite"
              link
              type="danger"
              :loading="actionLoading === `cancel:${row.id}`"
              @click="changeStatus(row, 'cancel')"
            >
              取消
            </ElButton>
          </template>
        </ElTableColumn>
      </ElTable>

      <div v-if="total > 0" class="pagination-row">
        <ElPagination
          v-model:current-page="page"
          v-model:page-size="size"
          :page-sizes="[10, 20, 50]"
          :total="total"
          layout="total, sizes, prev, pager, next"
          @current-change="handleCurrentChange"
          @size-change="handleSizeChange"
        />
      </div>
    </ElCard>

    <ElDialog
      v-model="dialogVisible"
      :title="dialogTitle"
      width="min(760px, 96vw)"
      :close-on-click-modal="false"
      :close-on-press-escape="!saving"
      @closed="handleDialogClosed"
    >
      <ApiErrorAlert v-if="formError" :error="formError" title="生产订单保存失败" />

      <ElForm
        ref="formRef"
        :model="form"
        :rules="rules"
        label-position="top"
        @submit.prevent
      >
        <ElRow :gutter="16">
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="产品" prop="productItemId">
              <RemoteEntitySelect
                v-model="form.productItemId"
                entity="item"
                :fallback="productFallback"
                :disabled="saving || bomLoading"
                placeholder="选择要生产的产品"
                @change="handleProductChange"
              />
            </ElFormItem>
          </ElCol>
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="生产仓库" prop="warehouseId">
              <RemoteEntitySelect
                v-model="form.warehouseId"
                entity="warehouse"
                :fallback="warehouseFallback"
                :disabled="saving"
                placeholder="选择仓库"
              />
            </ElFormItem>
          </ElCol>
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="计划数量" prop="plannedQty">
              <ElInputNumber
                v-model="form.plannedQty"
                :min="0.001"
                :step="1"
                :precision="3"
                :disabled="saving"
                controls-position="right"
                class="full-width"
              />
            </ElFormItem>
          </ElCol>
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="生效 BOM" prop="bomId">
              <ElSelect
                v-model="form.bomId"
                :loading="bomLoading"
                :disabled="saving || form.productItemId === null"
                placeholder="先选择产品"
                class="full-width"
                no-data-text="该产品暂无生效 BOM"
              >
                <ElOption
                  v-for="choice in bomChoices"
                  :key="choice.id"
                  :label="choice.label"
                  :value="choice.id"
                />
              </ElSelect>
            </ElFormItem>
          </ElCol>
        </ElRow>

        <ApiErrorAlert v-if="bomError" :error="bomError" title="生效 BOM 加载失败">
          <template #actions>
            <ElButton size="small" :loading="bomLoading" @click="retryBoms">重试</ElButton>
          </template>
        </ApiErrorAlert>

        <ElAlert
          v-if="form.productItemId !== null && !bomLoading && !bomError && bomChoices.length === 0"
          type="warning"
          :closable="false"
          show-icon
          title="该产品没有生效 BOM"
        >
          请先在 BOM 管理中将目标版本生效，再创建生产订单。
        </ElAlert>

        <ElAlert
          v-if="editingBomInactive"
          type="warning"
          :closable="false"
          show-icon
          title="当前所选 BOM 已不再生效"
        >
          保存时后端会重新校验 BOM 状态；请改选该产品当前生效的 BOM。
        </ElAlert>

        <p class="form-hint">
          产品必须是启用的组件或产成品，计划数量精确到 0.001。创建时保存所选生效 BOM 的版本；
          下达时重新校验并冻结材料数量快照。
        </p>
      </ElForm>

      <template #footer>
        <ElButton :disabled="saving" @click="dialogVisible = false">取消</ElButton>
        <ElButton type="primary" :loading="saving" @click="submit">保存</ElButton>
      </template>
    </ElDialog>

    <ElDialog
      v-model="detailVisible"
      :title="`生产订单详情${detailRecord ? ` · ${detailRecord.orderNo}` : ''}`"
      width="min(1120px, 96vw)"
      @closed="handleDetailClosed"
    >
      <template v-if="detailRecord">
        <ElDescriptions :column="2" border>
          <ElDescriptionsItem label="生产单号">{{ detailRecord.orderNo }}</ElDescriptionsItem>
          <ElDescriptionsItem label="状态">
            <ElTag :type="productionOrderStatusType(detailRecord.status)" effect="plain">
              {{ productionOrderStatusLabel(detailRecord.status) }}
            </ElTag>
          </ElDescriptionsItem>
          <ElDescriptionsItem label="产品">
            {{ detailRecord.productCode }} · {{ detailRecord.productName }}
          </ElDescriptionsItem>
          <ElDescriptionsItem label="仓库">
            {{ detailRecord.warehouseCode ?? `#${detailRecord.warehouseId}` }}
            <span v-if="detailRecord.warehouseName"> · {{ detailRecord.warehouseName }}</span>
          </ElDescriptionsItem>
          <ElDescriptionsItem label="计划数量">
            {{ formatQuantity(detailRecord.plannedQty) }} {{ detailRecord.unit }}
          </ElDescriptionsItem>
          <ElDescriptionsItem label="BOM 版本">
            V{{ detailRecord.bomVersion }}（#{{ detailRecord.bomId }}）
          </ElDescriptionsItem>
          <ElDescriptionsItem label="订单版本">{{ detailRecord.version }}</ElDescriptionsItem>
          <ElDescriptionsItem label="创建时间">
            {{ formatDateTime(detailRecord.createdAt) }}
          </ElDescriptionsItem>
          <ElDescriptionsItem label="更新时间">
            {{ formatDateTime(detailRecord.updatedAt) }}
          </ElDescriptionsItem>
        </ElDescriptions>

        <ElTabs v-model="detailTab" class="detail-lines">
          <ElTabPane label="材料快照" name="materials">
            <ElAlert
              v-if="detailRecord.status === 'DRAFT'"
              type="info"
              :closable="false"
              show-icon
              title="草稿尚未冻结材料"
            >
              材料明细会在下达时按当时生效的 BOM 冻结，之后不再随 BOM 修改而重算。
            </ElAlert>

            <ElTable
              :data="detailMaterials"
              size="small"
              row-key="id"
              empty-text="暂无材料快照"
              class="detail-lines"
            >
              <ElTableColumn prop="lineNo" label="行号" width="64" />
              <ElTableColumn label="组件" min-width="230">
                <template #default="{ row }">
                  <div class="stacked-cell">
                    <code>{{ row.componentCode }}</code>
                    <span>{{ row.componentName }} / {{ row.unit }}</span>
                  </div>
                </template>
              </ElTableColumn>
              <ElTableColumn label="需求数量" width="130">
                <template #default="{ row }">{{ formatQuantity(row.requiredQty) }}</template>
              </ElTableColumn>
              <ElTableColumn label="已领数量" width="130">
                <template #default="{ row }">{{ formatQuantity(row.issuedQty) }}</template>
              </ElTableColumn>
            </ElTable>

            <p class="muted-text">
              材料数量来自下达时保存的快照；领料和完工不会重新读取当前 BOM。
            </p>
          </ElTabPane>

          <ElTabPane v-if="canReadStock" label="库存流水" name="ledgers">
            <ApiErrorAlert
              v-if="ledgerError"
              :error="ledgerError"
              title="生产库存流水加载失败"
            >
              <template #actions>
                <ElButton
                  size="small"
                  :loading="ledgerLoading"
                  @click="loadOrderLedgers(detailRecord.id)"
                >
                  重试
                </ElButton>
              </template>
            </ApiErrorAlert>

            <ElTable
              v-loading="ledgerLoading"
              :data="ledgerRows"
              size="small"
              row-key="id"
              empty-text="该生产订单暂无库存流水"
            >
              <ElTableColumn label="流水号" min-width="150">
                <template #default="{ row }">
                  <code>{{ row.movementNo ?? `#${row.id ?? '-'}` }}</code>
                </template>
              </ElTableColumn>
              <ElTableColumn label="变动类型" width="120">
                <template #default="{ row }">{{ movementTypeLabel(row.movementType) }}</template>
              </ElTableColumn>
              <ElTableColumn label="产品" min-width="180">
                <template #default="{ row }">
                  {{ row.itemCode ?? `#${row.itemId}` }} · {{ row.itemName ?? '-' }}
                </template>
              </ElTableColumn>
              <ElTableColumn label="仓库" width="120">
                <template #default="{ row }">
                  {{ row.warehouseCode ?? `#${row.warehouseId}` }}
                </template>
              </ElTableColumn>
              <ElTableColumn label="在手变化" width="120">
                <template #default="{ row }">
                  <span :class="deltaClass(Number(row.onHandDelta))">
                    {{ formatDelta(row.onHandDelta) }}
                  </span>
                </template>
              </ElTableColumn>
              <ElTableColumn label="预占变化" width="120">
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
            <p v-if="ledgerTotal > 100" class="muted-text">
              共 {{ ledgerTotal }} 条，仅显示前 100 条；可到库存查询页按来源筛选。
            </p>
          </ElTabPane>

          <ElTabPane v-if="canReadStock" label="预占记录" name="reservations">
            <ApiErrorAlert
              v-if="reservationError"
              :error="reservationError"
              title="生产预占记录加载失败"
            >
              <template #actions>
                <ElButton
                  size="small"
                  :loading="reservationLoading"
                  @click="loadOrderReservations(detailRecord.id)"
                >
                  重试
                </ElButton>
              </template>
            </ApiErrorAlert>

            <ElTable
              v-loading="reservationLoading"
              :data="reservationRows"
              size="small"
              row-key="id"
              empty-text="该生产订单暂无预占记录"
            >
              <ElTableColumn label="requestId" min-width="190" show-overflow-tooltip>
                <template #default="{ row }">{{ row.requestId }}</template>
              </ElTableColumn>
              <ElTableColumn label="产品" min-width="200">
                <template #default="{ row }">
                  {{ row.itemCode ?? `#${row.itemId}` }} · {{ row.itemName ?? '-' }}
                </template>
              </ElTableColumn>
              <ElTableColumn label="仓库" width="130">
                <template #default="{ row }">
                  {{ row.warehouseCode ?? `#${row.warehouseId}` }}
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
            <p v-if="reservationTotal > 100" class="muted-text">
              共 {{ reservationTotal }} 条，仅显示前 100 条；可到库存查询页按来源筛选。
            </p>
          </ElTabPane>
        </ElTabs>

        <ElAlert
          v-if="!canReadStock"
          type="info"
          :closable="false"
          show-icon
          title="无库存查询权限"
          class="detail-lines"
        >
          当前账号缺少 inventory:stock:read 权限，因此不请求相关库存流水和预占记录。
        </ElAlert>

        <p v-if="canReadStock" class="muted-text detail-lines">
          库存流水按来源业务“生产订单”与订单 ID 查询，预占记录按
          ownerType=MANUFACTURING_ORDER 与相同订单 ID 查询，最多展示前 100 条。
        </p>
      </template>

      <template #footer>
        <ElButton @click="detailVisible = false">关闭</ElButton>
        <ElButton
          v-if="detailRecord?.status === 'DRAFT' && canWrite"
          type="success"
          :loading="actionLoading === `release:${detailRecord.id}`"
          @click="changeStatus(detailRecord, 'release')"
        >
          下达
        </ElButton>
        <ElButton
          v-if="detailRecord?.status === 'RELEASED' && canWrite"
          type="warning"
          :loading="actionLoading === `issue:${detailRecord.id}`"
          @click="changeStatus(detailRecord, 'issue')"
        >
          领料
        </ElButton>
        <ElButton
          v-if="detailRecord?.status === 'IN_PROGRESS' && canWrite"
          type="success"
          :loading="actionLoading === `complete:${detailRecord.id}`"
          @click="changeStatus(detailRecord, 'complete')"
        >
          完工
        </ElButton>
        <ElButton
          v-if="
            (detailRecord?.status === 'DRAFT' || detailRecord?.status === 'RELEASED') && canWrite
          "
          type="danger"
          plain
          :loading="actionLoading === `cancel:${detailRecord.id}`"
          @click="changeStatus(detailRecord, 'cancel')"
        >
          取消
        </ElButton>
      </template>
    </ElDialog>
  </section>
</template>
