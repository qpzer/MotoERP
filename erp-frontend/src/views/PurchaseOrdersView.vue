<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref } from 'vue'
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
  ElMessage,
  ElMessageBox,
  ElOption,
  ElPagination,
  ElRow,
  ElSelect,
  ElTable,
  ElTableColumn,
  ElTag,
} from 'element-plus'
import type { FormInstance, FormRules } from 'element-plus'
import { toApiError, type ApiError } from '../api/errors'
import { warehouseApi } from '../api/masterdata'
import {
  approvePurchaseOrder,
  cancelPurchaseOrder,
  createPurchaseOrder,
  createReceipt,
  getPurchaseOrder,
  getReceipt,
  listPurchaseOrders,
  listReceipts,
  updatePurchaseOrder,
  type PurchaseOrderPayload,
  type PurchaseOrderRecord,
  type ReceiptRecord,
} from '../api/purchase'
import type { MasterRecord } from '../api/types'
import ApiErrorAlert from '../components/ApiErrorAlert.vue'
import InstructionHistory from '../components/instructions/InstructionHistory.vue'
import type { InstructionView } from '../components/instructions/types'
import OrderLinesEditor from '../components/sales/OrderLinesEditor.vue'
import RemoteEntitySelect from '../components/selects/RemoteEntitySelect.vue'
import type { EntityOption } from '../components/selects/types'
import { useAuthStore } from '../stores/auth'
import {
  formatDateTime,
  formatMoney,
  formatQuantity,
  textValue,
} from '../utils/format'
import {
  createIdempotencyKey,
  shouldRotateIdempotencyKey,
} from '../utils/idempotency'
import {
  createOrderLineDraft,
  validateOrderLines,
  type OrderLineDraft,
} from '../utils/orderLines'
import { notifyApiError } from '../utils/notify'
import { startPolling, type PollingHandle } from '../utils/polling'
import {
  instructionStatusLabel,
  instructionStatusType,
  purchaseOrderStatusLabel,
  purchaseOrderStatusType,
} from '../utils/status'

const statusOptions = [
  { label: '草稿', value: 'DRAFT' },
  { label: '已审批', value: 'APPROVED' },
  { label: '收货中', value: 'RECEIVING' },
  { label: '已收货', value: 'RECEIVED' },
  { label: '已取消', value: 'CANCELLED' },
]

const sortOptions = [
  { label: '创建时间（新→旧）', value: 'createdAt,desc' },
  { label: '创建时间（旧→新）', value: 'createdAt,asc' },
]

const auth = useAuthStore()
const canWrite = computed(() => auth.hasAuthority('purchase:order:write'))
const canReceive = computed(() => auth.hasAuthority('purchase:receipt:write'))
const canReadWarehouse = computed(() => auth.hasAuthority('inventory:warehouse:read'))
const canReadSupplier = computed(() => auth.hasAuthority('purchase:supplier:read'))

const warehouseDirectory = ref<MasterRecord[]>([])
const rows = ref<PurchaseOrderRecord[]>([])
const total = ref(0)
const page = ref(1)
const size = ref(10)
const keyword = ref('')
const statusFilter = ref('')
const supplierId = ref<number | null>(null)
const sort = ref(sortOptions[0].value)
const loading = ref(false)
const loadError = ref<ApiError | null>(null)
const hasLoaded = ref(false)

interface OrderForm {
  supplierId: number | null
  warehouseId: number | null
  lines: OrderLineDraft[]
}

const dialogVisible = ref(false)
const dialogMode = ref<'create' | 'edit'>('create')
const editing = ref<PurchaseOrderRecord | null>(null)
const detailLoadingId = ref<number | null>(null)
const formRef = ref<FormInstance | null>(null)
const form = reactive<OrderForm>({
  supplierId: null,
  warehouseId: null,
  lines: [createOrderLineDraft()],
})
const formError = ref<ApiError | null>(null)
const lineError = ref('')
const saving = ref(false)
const saveKey = ref('')

const detailVisible = ref(false)
const detailRecord = ref<PurchaseOrderRecord | null>(null)

const receiptHistory = ref<ReceiptRecord[]>([])
const receiptHistoryLoading = ref(false)
const receiptHistoryError = ref<ApiError | null>(null)
const receiptRefreshingId = ref<number | null>(null)
const lastReceipt = ref<{
  orderId: number
  receipt: ReceiptRecord
  httpStatus: number
} | null>(null)
let receiptPolling: PollingHandle | null = null

const actionLoading = ref<string | null>(null)
const actionKeys = new Map<string, string>()

const dialogTitle = computed(() =>
  dialogMode.value === 'create' ? '新建采购订单' : '编辑采购订单',
)

const supplierFallback = computed<EntityOption | null>(() =>
  editing.value
    ? {
        id: editing.value.supplierId,
        code: editing.value.supplierCode,
        name: editing.value.supplierName,
      }
    : null,
)

const warehouseFallback = computed<EntityOption | null>(() => {
  if (!editing.value) {
    return null
  }
  const warehouse = warehouseDirectory.value.find((item) => item.id === editing.value?.warehouseId)
  return {
    id: editing.value.warehouseId,
    code: editing.value.warehouseCode ?? warehouse?.code ?? `#${editing.value.warehouseId}`,
    name: warehouse?.name ?? null,
  }
})

const rules: FormRules = {
  supplierId: [{ required: true, message: '请选择供应商', trigger: 'change' }],
  warehouseId: [{ required: true, message: '请选择收货仓库', trigger: 'change' }],
}

onMounted(() => {
  void loadOrders()
  if (canReadWarehouse.value) {
    void loadWarehouses()
  }
})

onBeforeUnmount(() => {
  stopReceiptPolling()
})

async function loadWarehouses(): Promise<void> {
  try {
    const result = await warehouseApi.list({ page: 1, size: 100, sort: 'code,asc' })
    warehouseDirectory.value = result.content
  } catch (error) {
    notifyApiError(error)
  }
}

async function loadOrders(): Promise<void> {
  loading.value = true
  loadError.value = null
  try {
    const result = await listPurchaseOrders({
      page: page.value,
      size: size.value,
      keyword: keyword.value,
      supplierId: supplierId.value,
      status: statusFilter.value || undefined,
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
  supplierId.value = null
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
  form.supplierId = null
  form.warehouseId = null
  form.lines = [createOrderLineDraft()]
  lineError.value = ''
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
  const target = row as PurchaseOrderRecord
  if (target.status !== 'DRAFT') {
    ElMessage.warning('只有草稿采购订单可以编辑')
    return
  }
  detailLoadingId.value = target.id
  try {
    const detail = await getPurchaseOrder(target.id)
    if (detail.status !== 'DRAFT') {
      ElMessage.warning('该采购订单已不是草稿状态，不能编辑')
      return
    }
    dialogMode.value = 'edit'
    editing.value = detail
    form.supplierId = detail.supplierId
    form.warehouseId = detail.warehouseId
    form.lines =
      detail.lines.length > 0
        ? detail.lines.map((line) =>
            createOrderLineDraft({
              itemId: line.itemId,
              quantity: Number(line.quantity),
              unitPrice: Number(line.unitPrice),
              itemCode: line.itemCode,
              itemName: line.itemName,
              unit: line.unit,
            }),
          )
        : [createOrderLineDraft()]
    formError.value = null
    lineError.value = ''
    saveKey.value = createIdempotencyKey()
    dialogVisible.value = true
    void nextTick(() => formRef.value?.clearValidate())
  } catch (error) {
    notifyApiError(error)
  } finally {
    detailLoadingId.value = null
  }
}

async function submit(): Promise<void> {
  if (saving.value) {
    return
  }
  const formInstance = formRef.value
  if (!formInstance || form.supplierId === null || form.warehouseId === null) {
    return
  }
  const valid = await formInstance.validate().catch(() => false)
  if (!valid) {
    return
  }
  const lineMessage = validateOrderLines(form.lines)
  if (lineMessage) {
    lineError.value = lineMessage
    return
  }
  const payload: PurchaseOrderPayload = {
    supplierId: form.supplierId,
    warehouseId: form.warehouseId,
    lines: form.lines.map((line) => ({
      itemId: line.itemId as number,
      quantity: line.quantity,
      unitPrice: line.unitPrice,
    })),
  }
  if (dialogMode.value === 'edit' && editing.value) {
    payload.version = editing.value.version
  }
  saving.value = true
  formError.value = null
  try {
    if (dialogMode.value === 'create') {
      await createPurchaseOrder(payload, saveKey.value)
      ElMessage.success('采购订单创建成功')
    } else if (editing.value) {
      await updatePurchaseOrder(editing.value.id, payload, saveKey.value)
      ElMessage.success('采购订单保存成功')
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

function handleDialogClosed(): void {
  formRef.value?.clearValidate()
  formError.value = null
  lineError.value = ''
  saveKey.value = ''
  saving.value = false
}

async function openDetail(row: unknown): Promise<void> {
  const target = row as PurchaseOrderRecord
  detailLoadingId.value = target.id
  try {
    const detail = await getPurchaseOrder(target.id)
    detailRecord.value = detail
    detailVisible.value = true
    if (lastReceipt.value?.orderId !== detail.id) {
      lastReceipt.value = null
    }
    receiptHistory.value = []
    await loadReceiptHistory(detail.id)
  } catch (error) {
    notifyApiError(error)
  } finally {
    detailLoadingId.value = null
  }
}

async function loadReceiptHistory(orderId: number): Promise<void> {
  receiptHistoryLoading.value = true
  receiptHistoryError.value = null
  try {
    const records = await listReceipts(orderId)
    if (detailRecord.value?.id !== orderId) {
      return
    }
    receiptHistory.value = records
    if (lastReceipt.value?.orderId === orderId) {
      const current = records.find((item) => item.id === lastReceipt.value?.receipt.id)
      if (current) {
        lastReceipt.value.receipt = current
      }
    }
    if (records.some((item) => item.status === 'PROCESSING')) {
      startReceiptPolling()
    } else {
      stopReceiptPolling()
    }
  } catch (error) {
    receiptHistoryError.value = toApiError(error)
    notifyApiError(error)
  } finally {
    receiptHistoryLoading.value = false
  }
}

function mergeReceipt(updated: ReceiptRecord): void {
  const list = [...receiptHistory.value]
  const index = list.findIndex((item) => item.id === updated.id)
  if (index >= 0) {
    list[index] = updated
  } else {
    list.unshift(updated)
  }
  receiptHistory.value = list
  if (lastReceipt.value?.receipt.id === updated.id) {
    lastReceipt.value.receipt = updated
  }
}

async function refreshReceipt(id: number): Promise<void> {
  receiptRefreshingId.value = id
  try {
    const updated = await getReceipt(id)
    mergeReceipt(updated)
    if (updated.status !== 'PROCESSING') {
      await refreshOrderAfterInstruction()
    }
  } catch (error) {
    notifyApiError(error)
  } finally {
    receiptRefreshingId.value = null
  }
}

async function refreshOrderAfterInstruction(): Promise<void> {
  const orderId = detailRecord.value?.id
  await loadOrders()
  if (!orderId) {
    return
  }
  try {
    const detail = await getPurchaseOrder(orderId)
    if (detailRecord.value?.id === orderId) {
      detailRecord.value = detail
    }
  } catch (error) {
    notifyApiError(error)
  }
}

function stopReceiptPolling(): void {
  receiptPolling?.stop()
  receiptPolling = null
}

function startReceiptPolling(): void {
  stopReceiptPolling()
  const orderId = detailRecord.value?.id
  if (!orderId || !detailVisible.value) {
    return
  }
  if (!receiptHistory.value.some((item) => item.status === 'PROCESSING')) {
    return
  }
  receiptPolling = startPolling(
    async () => {
      if (!detailVisible.value || detailRecord.value?.id !== orderId) {
        return false
      }
      const processing = receiptHistory.value.filter((item) => item.status === 'PROCESSING')
      if (processing.length === 0) {
        return false
      }
      let terminal = false
      for (const item of processing) {
        const updated = await getReceipt(item.id)
        mergeReceipt(updated)
        if (updated.status !== 'PROCESSING') {
          terminal = true
          if (updated.status === 'SUCCEEDED') {
            ElMessage.success(`收货指令 ${updated.receiptNo} 已完成`)
          } else {
            ElMessage.warning(
              `收货指令 ${updated.receiptNo} 失败：${updated.failureReason ?? '未返回原因'}`,
            )
          }
        }
      }
      if (terminal) {
        await refreshOrderAfterInstruction()
      }
      return receiptHistory.value.some((item) => item.status === 'PROCESSING')
    },
    {
      intervalMs: 3000,
      maxAttempts: 40,
      onError: (error) => {
        notifyApiError(error)
      },
    },
  )
}

const activeReceipt = computed<ReceiptRecord | null>(() => {
  const last = lastReceipt.value
  if (!last || detailRecord.value?.id !== last.orderId) {
    return null
  }
  return receiptHistory.value.find((item) => item.id === last.receipt.id) ?? last.receipt
})

const receiptNoticeType = computed<'success' | 'warning' | 'error'>(() => {
  if (activeReceipt.value?.status === 'SUCCEEDED') {
    return 'success'
  }
  if (activeReceipt.value?.status === 'FAILED') {
    return 'error'
  }
  return 'warning'
})

const receiptNoticeTitle = computed(() => {
  if (activeReceipt.value?.status === 'SUCCEEDED') {
    return '收货指令已完成'
  }
  if (activeReceipt.value?.status === 'FAILED') {
    return '收货指令失败'
  }
  return '收货指令已受理，等待库存完成事件'
})

const receiptInstructions = computed<InstructionView[]>(() =>
  receiptHistory.value.map((item) => ({
    id: item.id,
    instructionNo: item.receiptNo,
    status: item.status,
    requestId: item.requestId,
    eventId: item.eventId,
    failureReason: item.failureReason,
    version: item.version,
    createdAt: item.createdAt,
    updatedAt: item.updatedAt,
  })),
)

function handleDetailClosed(): void {
  stopReceiptPolling()
  detailRecord.value = null
  receiptHistory.value = []
  receiptHistoryError.value = null
  lastReceipt.value = null
}

async function changeOrderStatus(
  row: unknown,
  action: 'approve' | 'cancel',
): Promise<void> {
  const target = row as PurchaseOrderRecord
  const actionName = action === 'approve' ? '审批' : '取消'
  try {
    await ElMessageBox.confirm(
      action === 'approve'
        ? `审批采购订单 ${target.orderNo}？审批后不能编辑，可继续创建收货指令。`
        : `确认取消采购订单 ${target.orderNo}？取消后不能恢复。`,
      `${actionName}采购订单`,
      {
        confirmButtonText: action === 'approve' ? '确认审批' : '确认取消',
        cancelButtonText: '返回',
        type: 'warning',
      },
    )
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
    if (action === 'approve') {
      await approvePurchaseOrder(target.id, target.version, key)
    } else {
      await cancelPurchaseOrder(target.id, target.version, key)
    }
    actionKeys.delete(mapKey)
    ElMessage.success(`采购订单已${actionName}`)
    await loadOrders()
    if (detailRecord.value?.id === target.id) {
      try {
        detailRecord.value = await getPurchaseOrder(target.id)
      } catch (detailError) {
        notifyApiError(detailError)
      }
    }
  } catch (error) {
    const apiError = notifyApiError(error)
    if (shouldRotateIdempotencyKey(apiError)) {
      actionKeys.delete(mapKey)
    }
    if (apiError.status !== null) {
      await loadOrders()
    }
  } finally {
    actionLoading.value = null
  }
}

async function receiveOrder(row: unknown): Promise<void> {
  const target = row as PurchaseOrderRecord
  if (target.status !== 'APPROVED') {
    ElMessage.warning('只有已审批采购订单可以收货')
    return
  }
  try {
    await ElMessageBox.confirm(
      `对采购订单 ${target.orderNo} 创建收货指令？接口只表示指令已受理，库存完成事件回写前不会显示为已收货。`,
      '收货',
      {
        confirmButtonText: '创建收货指令',
        cancelButtonText: '返回',
        type: 'warning',
      },
    )
  } catch {
    return
  }

  const mapKey = `receive:${target.id}`
  let key = actionKeys.get(mapKey)
  if (!key) {
    key = createIdempotencyKey()
    actionKeys.set(mapKey, key)
  }
  actionLoading.value = mapKey
  try {
    const result = await createReceipt(target.id, key)
    actionKeys.delete(mapKey)
    lastReceipt.value = {
      orderId: target.id,
      receipt: result.data,
      httpStatus: result.status,
    }
    ElMessage.success(
      `收货指令已受理（HTTP ${result.status}），等待库存完成事件`,
    )
    detailRecord.value = target
    detailVisible.value = true
    try {
      detailRecord.value = await getPurchaseOrder(target.id)
    } catch (detailError) {
      notifyApiError(detailError)
    }
    await loadReceiptHistory(target.id)
    await loadOrders()
  } catch (error) {
    const apiError = notifyApiError(error)
    if (shouldRotateIdempotencyKey(apiError)) {
      actionKeys.delete(mapKey)
    }
    if (apiError.status !== null) {
      await loadOrders()
    }
  } finally {
    actionLoading.value = null
  }
}

function orderSupplierLabel(value: unknown): string {
  const row = value as PurchaseOrderRecord
  return `${row.supplierCode} · ${row.supplierName}`
}

function orderWarehouseLabel(value: unknown): string {
  const row = value as PurchaseOrderRecord
  const warehouse = warehouseDirectory.value.find((item) => item.id === row.warehouseId)
  return row.warehouseCode ?? warehouse?.code ?? `#${row.warehouseId}`
}
</script>

<template>
  <section class="page">
    <div class="page-heading">
      <div>
        <h1>采购订单</h1>
        <p>
          草稿可编辑、审批或取消；审批后可创建收货指令。收货为异步流程，
          接口返回 202 仅表示受理，最终结果以库存完成事件回写后的指令状态为准。
        </p>
      </div>
      <ElButton v-if="canWrite" type="primary" @click="openCreate">新建采购订单</ElButton>
    </div>

    <ElCard class="data-card">
      <div class="toolbar">
        <div class="toolbar-fields">
          <ElInput
            v-model="keyword"
            class="keyword-input"
            clearable
            placeholder="搜索采购单号"
            @keyup.enter="search"
          />
          <RemoteEntitySelect
            v-if="canReadSupplier"
            v-model="supplierId"
            entity="supplier"
            placeholder="全部供应商"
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

      <ApiErrorAlert v-if="loadError" :error="loadError" title="采购订单加载失败">
        <template #actions>
          <ElButton size="small" @click="loadOrders">重试</ElButton>
        </template>
      </ApiErrorAlert>

      <ElTable
        v-loading="loading"
        :data="rows"
        row-key="id"
        :empty-text="loadError ? '采购订单加载失败' : hasLoaded ? '暂无采购订单' : '正在加载采购订单'"
        class="data-table"
      >
        <ElTableColumn prop="orderNo" label="采购单号" min-width="150">
          <template #default="{ row }"><code>{{ row.orderNo }}</code></template>
        </ElTableColumn>
        <ElTableColumn label="供应商" min-width="190" show-overflow-tooltip>
          <template #default="{ row }">{{ orderSupplierLabel(row) }}</template>
        </ElTableColumn>
        <ElTableColumn label="状态" width="90">
          <template #default="{ row }">
            <ElTag :type="purchaseOrderStatusType(row.status)" effect="plain">
              {{ purchaseOrderStatusLabel(row.status) }}
            </ElTag>
          </template>
        </ElTableColumn>
        <ElTableColumn label="总金额" width="130">
          <template #default="{ row }">
            {{ formatMoney(row.totalAmount) }}
            <span class="muted-text">{{ row.currency }}</span>
          </template>
        </ElTableColumn>
        <ElTableColumn label="仓库" width="110">
          <template #default="{ row }">{{ orderWarehouseLabel(row) }}</template>
        </ElTableColumn>
        <ElTableColumn label="当前收货指令" width="120">
          <template #default="{ row }">{{ row.currentReceiptId ?? '-' }}</template>
        </ElTableColumn>
        <ElTableColumn label="最近错误" min-width="150" show-overflow-tooltip>
          <template #default="{ row }">
            <span v-if="row.lastError" class="danger-text">{{ row.lastError }}</span>
            <span v-else>-</span>
          </template>
        </ElTableColumn>
        <ElTableColumn prop="version" label="版本" width="80" />
        <ElTableColumn label="更新时间" width="175">
          <template #default="{ row }">{{ formatDateTime(row.updatedAt) }}</template>
        </ElTableColumn>
        <ElTableColumn label="操作" width="330" fixed="right">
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
              :loading="actionLoading === `approve:${row.id}`"
              @click="changeOrderStatus(row, 'approve')"
            >
              审批
            </ElButton>
            <ElButton
              v-if="row.status === 'APPROVED' && canReceive"
              link
              type="warning"
              :loading="actionLoading === `receive:${row.id}`"
              @click="receiveOrder(row)"
            >
              收货
            </ElButton>
            <ElButton
              v-if="(row.status === 'DRAFT' || row.status === 'APPROVED') && canWrite"
              link
              type="danger"
              :loading="actionLoading === `cancel:${row.id}`"
              @click="changeOrderStatus(row, 'cancel')"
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
      width="min(920px, 96vw)"
      :close-on-click-modal="false"
      :close-on-press-escape="!saving"
      @closed="handleDialogClosed"
    >
      <ApiErrorAlert v-if="formError" :error="formError" title="采购订单保存失败" />

      <ElForm
        ref="formRef"
        :model="form"
        :rules="rules"
        label-position="top"
        @submit.prevent
      >
        <ElRow :gutter="16">
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="供应商" prop="supplierId">
              <RemoteEntitySelect
                v-model="form.supplierId"
                entity="supplier"
                :fallback="supplierFallback"
                :disabled="saving"
                placeholder="选择供应商"
              />
            </ElFormItem>
          </ElCol>
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="收货仓库" prop="warehouseId">
              <RemoteEntitySelect
                v-model="form.warehouseId"
                entity="warehouse"
                :fallback="warehouseFallback"
                :disabled="saving"
                placeholder="选择仓库"
              />
            </ElFormItem>
          </ElCol>
        </ElRow>
      </ElForm>

      <OrderLinesEditor
        v-model:lines="form.lines"
        :disabled="saving"
        @changed="lineError = ''"
      />

      <ElAlert
        v-if="lineError"
        :title="lineError"
        type="error"
        :closable="false"
        show-icon
        class="line-error"
      />

      <template #footer>
        <ElButton :disabled="saving" @click="dialogVisible = false">取消</ElButton>
        <ElButton type="primary" :loading="saving" @click="submit">保存</ElButton>
      </template>
    </ElDialog>

    <ElDialog
      v-model="detailVisible"
      :title="`采购订单详情${detailRecord ? ` · ${detailRecord.orderNo}` : ''}`"
      width="min(1080px, 96vw)"
      @closed="handleDetailClosed"
    >
      <template v-if="detailRecord">
        <ElAlert
          v-if="detailRecord.lastError"
          type="error"
          :closable="false"
          show-icon
          title="最近一次失败原因"
          class="dialog-error"
        >
          {{ detailRecord.lastError }}
        </ElAlert>

        <ElAlert
          v-if="activeReceipt"
          :type="receiptNoticeType"
          :closable="false"
          show-icon
          :title="receiptNoticeTitle"
          class="dialog-error"
        >
          <p>
            指令 <code>{{ activeReceipt.receiptNo }}</code>，当前状态
            <ElTag :type="instructionStatusType(activeReceipt.status)" effect="plain" size="small">
              {{ instructionStatusLabel(activeReceipt.status) }}
            </ElTag>
            <span v-if="lastReceipt">
              （受理接口 HTTP {{ lastReceipt.httpStatus }}）
            </span>
          </p>
          <p v-if="activeReceipt.status === 'PROCESSING'">
            <template v-if="lastReceipt?.httpStatus === 202">
              HTTP 202 只表示指令已受理，尚未最终成功；页面每 3 秒自动刷新一次，
              最多持续约 2 分钟，也可随时手动刷新。
            </template>
            <template v-else>
              接口返回 HTTP {{ lastReceipt?.httpStatus }}，当前状态仍为处理中；
              页面每 3 秒自动刷新一次，最多持续约 2 分钟，也可随时手动刷新。
            </template>
          </p>
          <p v-else-if="activeReceipt.status === 'SUCCEEDED'">
            库存完成事件已处理，最终结果以当前指令状态为准。
          </p>
          <p v-else-if="activeReceipt.status === 'FAILED'">
            失败原因：{{ activeReceipt.failureReason ?? '后端未返回失败原因' }}
          </p>
          <p>
            requestId：<code>{{ textValue(activeReceipt.requestId) }}</code>
            · eventId：<code>{{ textValue(activeReceipt.eventId) }}</code>
          </p>
          <p class="muted-text">
            创建时间 {{ formatDateTime(activeReceipt.createdAt) }} ·
            更新时间 {{ formatDateTime(activeReceipt.updatedAt) }}
          </p>
        </ElAlert>

        <ElDescriptions :column="2" border>
          <ElDescriptionsItem label="采购单号">{{ detailRecord.orderNo }}</ElDescriptionsItem>
          <ElDescriptionsItem label="状态">
            <ElTag :type="purchaseOrderStatusType(detailRecord.status)" effect="plain">
              {{ purchaseOrderStatusLabel(detailRecord.status) }}
            </ElTag>
          </ElDescriptionsItem>
          <ElDescriptionsItem label="供应商">
            {{ detailRecord.supplierCode }} · {{ detailRecord.supplierName }}
          </ElDescriptionsItem>
          <ElDescriptionsItem label="收货仓库">
            {{ detailRecord.warehouseCode ?? `#${detailRecord.warehouseId}` }}
          </ElDescriptionsItem>
          <ElDescriptionsItem label="当前收货指令">
            {{ detailRecord.currentReceiptId ?? '-' }}
          </ElDescriptionsItem>
          <ElDescriptionsItem label="总额">
            {{ formatMoney(detailRecord.totalAmount) }} {{ detailRecord.currency }}
          </ElDescriptionsItem>
          <ElDescriptionsItem label="创建人 ID">
            {{ detailRecord.createdBy }}
          </ElDescriptionsItem>
          <ElDescriptionsItem label="版本">{{ detailRecord.version }}</ElDescriptionsItem>
          <ElDescriptionsItem label="创建时间">
            {{ formatDateTime(detailRecord.createdAt) }}
          </ElDescriptionsItem>
          <ElDescriptionsItem label="更新时间">
            {{ formatDateTime(detailRecord.updatedAt) }}
          </ElDescriptionsItem>
        </ElDescriptions>

        <ElTable :data="detailRecord.lines" size="small" row-key="id" class="detail-lines">
          <ElTableColumn prop="lineNo" label="行号" width="64" />
          <ElTableColumn label="产品" min-width="220">
            <template #default="{ row }">
              <div class="stacked-cell">
                <code>{{ row.itemCode }}</code>
                <span>{{ row.itemName }} / {{ row.unit }}</span>
              </div>
            </template>
          </ElTableColumn>
          <ElTableColumn label="数量" width="120">
            <template #default="{ row }">{{ formatQuantity(row.quantity) }}</template>
          </ElTableColumn>
          <ElTableColumn label="单价" width="120">
            <template #default="{ row }">{{ formatMoney(row.unitPrice) }}</template>
          </ElTableColumn>
          <ElTableColumn label="行金额" width="130">
            <template #default="{ row }">{{ formatMoney(row.lineAmount) }}</template>
          </ElTableColumn>
        </ElTable>

        <ApiErrorAlert
          v-if="receiptHistoryError"
          :error="receiptHistoryError"
          title="收货历史加载失败"
          class="detail-lines"
        >
          <template #actions>
            <ElButton
              size="small"
              :loading="receiptHistoryLoading"
              @click="loadReceiptHistory(detailRecord.id)"
            >
              重试
            </ElButton>
          </template>
        </ApiErrorAlert>

        <InstructionHistory
          title="收货历史"
          :records="receiptInstructions"
          :loading="receiptHistoryLoading"
          :refreshing-id="receiptRefreshingId"
          empty-text="该采购订单还没有收货指令"
          class="detail-lines"
          @refresh="refreshReceipt"
          @refresh-all="loadReceiptHistory(detailRecord.id)"
        />
      </template>

      <template #footer>
        <ElButton @click="detailVisible = false">关闭</ElButton>
        <ElButton
          v-if="detailRecord?.status === 'DRAFT' && canWrite"
          type="success"
          :loading="actionLoading === `approve:${detailRecord.id}`"
          @click="changeOrderStatus(detailRecord, 'approve')"
        >
          审批
        </ElButton>
        <ElButton
          v-if="detailRecord?.status === 'APPROVED' && canReceive"
          type="warning"
          :loading="actionLoading === `receive:${detailRecord.id}`"
          @click="receiveOrder(detailRecord)"
        >
          收货
        </ElButton>
        <ElButton
          v-if="
            (detailRecord?.status === 'DRAFT' || detailRecord?.status === 'APPROVED') && canWrite
          "
          type="danger"
          plain
          :loading="actionLoading === `cancel:${detailRecord.id}`"
          @click="changeOrderStatus(detailRecord, 'cancel')"
        >
          取消
        </ElButton>
      </template>
    </ElDialog>
  </section>
</template>
