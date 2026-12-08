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
import { getStockSummary, type StockSummary } from '../api/inventory'
import { warehouseApi } from '../api/masterdata'
import type { MasterRecord } from '../api/types'
import {
  cancelSalesOrder,
  confirmSalesOrder,
  createSalesOrder,
  createShipment,
  getDemoFaultState,
  getSalesOrder,
  getShipment,
  listSalesOrders,
  listShipments,
  parseDemoFaultEnabled,
  setDemoFaultState,
  updateSalesOrder,
  type SalesOrderPayload,
  type SalesOrderRecord,
  type ShipmentRecord,
} from '../api/sales'
import { ApiError, toApiError } from '../api/errors'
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
  salesOrderStatusLabel,
  salesOrderStatusType,
} from '../utils/status'

const statusOptions = [
  { label: '草稿', value: 'DRAFT' },
  { label: '已确认', value: 'CONFIRMED' },
  { label: '发货中', value: 'SHIPPING' },
  { label: '已发货', value: 'SHIPPED' },
  { label: '已取消', value: 'CANCELLED' },
]

const sortOptions = [
  { label: '创建时间（新→旧）', value: 'createdAt,desc' },
  { label: '创建时间（旧→新）', value: 'createdAt,asc' },
]

const auth = useAuthStore()
const canWrite = computed(() => auth.hasAuthority('sales:order:write'))
const canShip = computed(() => auth.hasAuthority('sales:shipment:write'))
const canFault = computed(() => auth.hasAuthority('demo:fault:write'))
const canReadStock = computed(() => auth.hasAuthority('inventory:stock:read'))
const canReadWarehouse = computed(() => auth.hasAuthority('inventory:warehouse:read'))
const canReadCustomer = computed(() => auth.hasAuthority('crm:customer:read'))

const warehouseDirectory = ref<MasterRecord[]>([])
const rows = ref<SalesOrderRecord[]>([])
const total = ref(0)
const page = ref(1)
const size = ref(10)
const keyword = ref('')
const statusFilter = ref('')
const customerId = ref<number | null>(null)
const sort = ref(sortOptions[0].value)
const loading = ref(false)
const loadError = ref<ApiError | null>(null)
const hasLoaded = ref(false)

interface OrderForm {
  customerId: number | null
  warehouseId: number | null
  lines: OrderLineDraft[]
}

const dialogVisible = ref(false)
const dialogMode = ref<'create' | 'edit'>('create')
const editing = ref<SalesOrderRecord | null>(null)
const detailLoadingId = ref<number | null>(null)
const formRef = ref<FormInstance | null>(null)
const form = reactive<OrderForm>({
  customerId: null,
  warehouseId: null,
  lines: [createOrderLineDraft()],
})
const formError = ref<ApiError | null>(null)
const lineError = ref('')
const saving = ref(false)
const saveKey = ref('')

const detailVisible = ref(false)
const detailRecord = ref<SalesOrderRecord | null>(null)

const shipmentHistory = ref<ShipmentRecord[]>([])
const shipmentHistoryLoading = ref(false)
const shipmentHistoryError = ref<ApiError | null>(null)
const shipmentRefreshingId = ref<number | null>(null)
const lastShipment = ref<{
  orderId: number
  shipment: ShipmentRecord
  httpStatus: number
} | null>(null)
let shipmentPolling: PollingHandle | null = null

const actionLoading = ref<string | null>(null)
const actionKeys = new Map<string, string>()

const faultLoading = ref(false)
const faultSaving = ref(false)
const faultEnabled = ref<boolean | null>(null)
const faultError = ref<ApiError | null>(null)
const faultKey = ref('')
const stockSummary = ref<StockSummary | null>(null)
const stockSummaryLoading = ref(false)
const stockSummaryError = ref<ApiError | null>(null)

const dialogTitle = computed(() =>
  dialogMode.value === 'create' ? '新建销售订单' : '编辑销售订单',
)

const customerFallback = computed<EntityOption | null>(() =>
  editing.value
    ? {
        id: editing.value.customerId,
        code: editing.value.customerCode,
        name: editing.value.customerName,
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

const faultStateLabel = computed(() => {
  if (faultEnabled.value === null) {
    return '状态未知'
  }
  return faultEnabled.value ? '已开启' : '已关闭'
})

const faultStateType = computed<'success' | 'warning' | 'info'>(() => {
  if (faultEnabled.value === null) {
    return 'info'
  }
  return faultEnabled.value ? 'warning' : 'success'
})

const rules: FormRules = {
  customerId: [{ required: true, message: '请选择客户', trigger: 'change' }],
  warehouseId: [{ required: true, message: '请选择仓库', trigger: 'change' }],
}

onMounted(() => {
  void loadOrders()
  if (canReadWarehouse.value) {
    void loadWarehouses()
  }
  if (canFault.value) {
    void loadFaultState()
    void loadStockSummary()
  }
})

onBeforeUnmount(() => {
  stopShipmentPolling()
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
    const result = await listSalesOrders({
      page: page.value,
      size: size.value,
      keyword: keyword.value,
      status: statusFilter.value || undefined,
      customerId: customerId.value,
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
  customerId.value = null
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
  form.customerId = null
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
  const target = row as SalesOrderRecord
  if (target.status !== 'DRAFT') {
    ElMessage.warning('只有草稿订单可以编辑')
    return
  }
  detailLoadingId.value = target.id
  try {
    const detail = await getSalesOrder(target.id)
    if (detail.status !== 'DRAFT') {
      ElMessage.warning('该订单已不是草稿状态，不能编辑')
      return
    }
    dialogMode.value = 'edit'
    editing.value = detail
    form.customerId = detail.customerId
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

async function openDetail(row: unknown): Promise<void> {
  const target = row as SalesOrderRecord
  detailLoadingId.value = target.id
  try {
    const detail = await getSalesOrder(target.id)
    detailRecord.value = detail
    detailVisible.value = true
    if (lastShipment.value?.orderId !== detail.id) {
      lastShipment.value = null
    }
    shipmentHistory.value = []
    await loadShipmentHistory(detail.id)
  } catch (error) {
    notifyApiError(error)
  } finally {
    detailLoadingId.value = null
  }
}

async function loadShipmentHistory(orderId: number): Promise<void> {
  shipmentHistoryLoading.value = true
  shipmentHistoryError.value = null
  try {
    const records = await listShipments(orderId)
    if (detailRecord.value?.id !== orderId) {
      return
    }
    shipmentHistory.value = records
    if (lastShipment.value?.orderId === orderId) {
      const current = records.find((item) => item.id === lastShipment.value?.shipment.id)
      if (current) {
        lastShipment.value.shipment = current
      }
    }
    if (records.some((item) => item.status === 'PROCESSING')) {
      startShipmentPolling()
    } else {
      stopShipmentPolling()
    }
  } catch (error) {
    shipmentHistoryError.value = toApiError(error)
    notifyApiError(error)
  } finally {
    shipmentHistoryLoading.value = false
  }
}

function mergeShipment(updated: ShipmentRecord): void {
  const list = [...shipmentHistory.value]
  const index = list.findIndex((item) => item.id === updated.id)
  if (index >= 0) {
    list[index] = updated
  } else {
    list.unshift(updated)
  }
  shipmentHistory.value = list
  if (lastShipment.value?.shipment.id === updated.id) {
    lastShipment.value.shipment = updated
  }
}

async function refreshShipment(id: number): Promise<void> {
  shipmentRefreshingId.value = id
  try {
    const updated = await getShipment(id)
    mergeShipment(updated)
    if (updated.status !== 'PROCESSING') {
      await refreshOrderAfterInstruction()
    }
  } catch (error) {
    notifyApiError(error)
  } finally {
    shipmentRefreshingId.value = null
  }
}

async function refreshOrderAfterInstruction(): Promise<void> {
  const orderId = detailRecord.value?.id
  await loadOrders()
  if (!orderId) {
    return
  }
  try {
    const detail = await getSalesOrder(orderId)
    if (detailRecord.value?.id === orderId) {
      detailRecord.value = detail
    }
  } catch (error) {
    notifyApiError(error)
  }
}

function stopShipmentPolling(): void {
  shipmentPolling?.stop()
  shipmentPolling = null
}

function startShipmentPolling(): void {
  stopShipmentPolling()
  const orderId = detailRecord.value?.id
  if (!orderId || !detailVisible.value) {
    return
  }
  if (!shipmentHistory.value.some((item) => item.status === 'PROCESSING')) {
    return
  }
  shipmentPolling = startPolling(
    async () => {
      if (!detailVisible.value || detailRecord.value?.id !== orderId) {
        return false
      }
      const processing = shipmentHistory.value.filter((item) => item.status === 'PROCESSING')
      if (processing.length === 0) {
        return false
      }
      let terminal = false
      for (const item of processing) {
        const updated = await getShipment(item.id)
        mergeShipment(updated)
        if (updated.status !== 'PROCESSING') {
          terminal = true
          if (updated.status === 'SUCCEEDED') {
            ElMessage.success(`发货指令 ${updated.shipmentNo} 已完成`)
          } else {
            ElMessage.warning(
              `发货指令 ${updated.shipmentNo} 失败：${updated.failureReason ?? '未返回原因'}`,
            )
          }
        }
      }
      if (terminal) {
        await refreshOrderAfterInstruction()
      }
      return shipmentHistory.value.some((item) => item.status === 'PROCESSING')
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

const activeShipment = computed<ShipmentRecord | null>(() => {
  const last = lastShipment.value
  if (!last || detailRecord.value?.id !== last.orderId) {
    return null
  }
  return shipmentHistory.value.find((item) => item.id === last.shipment.id) ?? last.shipment
})

const shipmentNoticeType = computed<'success' | 'warning' | 'error'>(() => {
  if (activeShipment.value?.status === 'SUCCEEDED') {
    return 'success'
  }
  if (activeShipment.value?.status === 'FAILED') {
    return 'error'
  }
  return 'warning'
})

const shipmentNoticeTitle = computed(() => {
  if (activeShipment.value?.status === 'SUCCEEDED') {
    return '发货指令已完成'
  }
  if (activeShipment.value?.status === 'FAILED') {
    return '发货指令失败'
  }
  return '发货指令已受理，等待库存完成事件'
})

const shipmentInstructions = computed<InstructionView[]>(() =>
  shipmentHistory.value.map((item) => ({
    id: item.id,
    instructionNo: item.shipmentNo,
    status: item.status,
    requestId: item.requestId,
    eventId: item.eventId,
    failureReason: item.failureReason,
    version: item.version,
    createdAt: item.createdAt,
    updatedAt: item.updatedAt,
  })),
)

const currentShipmentLabel = computed(() => {
  if (detailRecord.value?.currentShipmentId) {
    return `#${detailRecord.value.currentShipmentId}`
  }
  const found =
    shipmentHistory.value.find((item) => item.status === 'PROCESSING') ??
    shipmentHistory.value[0]
  return found ? `${found.shipmentNo}（#${found.id}）` : '-'
})

function handleDetailClosed(): void {
  stopShipmentPolling()
  detailRecord.value = null
  shipmentHistory.value = []
  shipmentHistoryError.value = null
  lastShipment.value = null
}

async function submit(): Promise<void> {
  if (saving.value) {
    return
  }
  const formInstance = formRef.value
  if (!formInstance || form.customerId === null || form.warehouseId === null) {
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
  const payload: SalesOrderPayload = {
    customerId: form.customerId,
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
      await createSalesOrder(payload, saveKey.value)
      ElMessage.success('销售订单创建成功')
    } else if (editing.value) {
      await updateSalesOrder(editing.value.id, payload, saveKey.value)
      ElMessage.success('销售订单保存成功')
    }
    saveKey.value = ''
    dialogVisible.value = false
    await loadOrders()
    if (canFault.value) {
      await loadStockSummary()
    }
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

async function changeOrderStatus(
  row: unknown,
  action: 'confirm' | 'cancel',
): Promise<void> {
  const target = row as SalesOrderRecord
  const actionName = action === 'confirm' ? '确认' : '取消'
  try {
    await ElMessageBox.confirm(
      action === 'confirm'
        ? `确认订单 ${target.orderNo}？确认会触发库存预占；如 AT 故障注入开启，可能真实回滚并返回错误。`
        : `确认取消订单 ${target.orderNo}？取消后不能恢复。`,
      `${actionName}销售订单`,
      {
        confirmButtonText: action === 'confirm' ? '确认订单' : '确认取消',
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
    if (action === 'confirm') {
      await confirmSalesOrder(target.id, key)
    } else {
      await cancelSalesOrder(target.id, key)
    }
    actionKeys.delete(mapKey)
    ElMessage.success(`订单已${actionName}`)
    await loadOrders()
    if (canFault.value) {
      await loadStockSummary()
    }
  } catch (error) {
    const apiError = notifyApiError(error)
    if (shouldRotateIdempotencyKey(apiError)) {
      actionKeys.delete(mapKey)
    }
    if (apiError.status !== null) {
      await loadOrders()
      if (canFault.value) {
        await loadStockSummary()
      }
    }
  } finally {
    actionLoading.value = null
  }
}

async function shipOrder(row: unknown): Promise<void> {
  const target = row as SalesOrderRecord
  if (target.status !== 'CONFIRMED') {
    ElMessage.warning('只有已确认订单可以发货')
    return
  }
  try {
    await ElMessageBox.confirm(
      `对订单 ${target.orderNo} 创建发货指令？接口只表示指令已受理，库存完成事件回写前不会显示为已发货。`,
      '发货',
      {
        confirmButtonText: '创建发货指令',
        cancelButtonText: '返回',
        type: 'warning',
      },
    )
  } catch {
    return
  }

  const mapKey = `ship:${target.id}`
  let key = actionKeys.get(mapKey)
  if (!key) {
    key = createIdempotencyKey()
    actionKeys.set(mapKey, key)
  }
  actionLoading.value = mapKey
  try {
    const result = await createShipment(target.id, key)
    actionKeys.delete(mapKey)
    lastShipment.value = {
      orderId: target.id,
      shipment: result.data,
      httpStatus: result.status,
    }
    ElMessage.success(
      `发货指令已受理（HTTP ${result.status}），等待库存完成事件`,
    )
    detailRecord.value = target
    detailVisible.value = true
    try {
      detailRecord.value = await getSalesOrder(target.id)
    } catch (detailError) {
      notifyApiError(detailError)
    }
    await loadShipmentHistory(target.id)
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

async function loadFaultState(): Promise<void> {
  if (!canFault.value) {
    return
  }
  faultLoading.value = true
  faultError.value = null
  try {
    const data = await getDemoFaultState()
    const enabled = parseDemoFaultEnabled(data)
    if (enabled === null) {
      faultError.value = new ApiError({
        status: null,
        code: 'DEMO_FAULT_STATE_UNKNOWN',
        message: '未能从后端响应中识别故障注入状态。',
      })
      return
    }
    faultEnabled.value = enabled
  } catch (error) {
    faultError.value = toApiError(error)
    notifyApiError(error)
  } finally {
    faultLoading.value = false
  }
}

async function loadStockSummary(): Promise<void> {
  if (!canReadStock.value) {
    return
  }
  stockSummaryLoading.value = true
  stockSummaryError.value = null
  try {
    stockSummary.value = await getStockSummary()
  } catch (error) {
    stockSummaryError.value = toApiError(error)
    notifyApiError(error)
  } finally {
    stockSummaryLoading.value = false
  }
}

async function toggleFault(): Promise<void> {
  if (faultEnabled.value === null) {
    return
  }
  const target = !faultEnabled.value
  try {
    await ElMessageBox.confirm(
      target
        ? '开启后，下一次销售订单确认会在库存预占成功后、销售提交前受控失败。仅演示环境生效，失败会返回真实错误和 traceId。'
        : '确认关闭 AT 回滚故障注入？关闭后订单确认将恢复正常链路。',
      target ? '开启 AT 回滚故障' : '关闭 AT 回滚故障',
      {
        confirmButtonText: target ? '开启故障' : '关闭故障',
        cancelButtonText: '取消',
        type: 'warning',
      },
    )
  } catch {
    return
  }

  if (!faultKey.value) {
    faultKey.value = createIdempotencyKey()
  }
  faultSaving.value = true
  faultError.value = null
  try {
    const response = await setDemoFaultState(target, faultKey.value)
    const parsed = parseDemoFaultEnabled(response)
    if (parsed !== null) {
      faultEnabled.value = parsed
    }
    faultKey.value = ''
    ElMessage.success(target ? 'AT 回滚故障注入已开启' : 'AT 回滚故障注入已关闭')
    await loadFaultState()
    await loadOrders()
    await loadStockSummary()
  } catch (error) {
    const apiError = toApiError(error)
    faultError.value = apiError
    notifyApiError(error)
    if (shouldRotateIdempotencyKey(apiError)) {
      faultKey.value = createIdempotencyKey()
    }
  } finally {
    faultSaving.value = false
  }
}

function orderCustomerLabel(value: unknown): string {
  const row = value as SalesOrderRecord
  return `${row.customerCode} · ${row.customerName}`
}

function orderWarehouseLabel(value: unknown): string {
  const row = value as SalesOrderRecord
  const warehouse = warehouseDirectory.value.find((item) => item.id === row.warehouseId)
  return row.warehouseCode ?? warehouse?.code ?? `#${row.warehouseId}`
}
</script>

<template>
  <section class="page">
    <div class="page-heading">
      <div>
        <h1>销售订单</h1>
        <p>
          草稿订单可编辑、确认或取消；确认会触发库存预占和 Seata AT 链路。
          已确认订单可取消，或由具备发货权限的账号创建发货指令；发货是异步流程，
          接口返回 202 仅表示受理，最终结果以库存完成事件回写后的指令状态为准。
        </p>
      </div>
      <ElButton v-if="canWrite" type="primary" @click="openCreate">新建销售订单</ElButton>
    </div>

    <ElCard v-if="canFault" class="fault-card">
      <template #header>
        <div class="card-heading">
          <span>演示：AT 回滚故障注入</span>
          <ElTag :type="faultStateType" effect="plain">{{ faultStateLabel }}</ElTag>
        </div>
      </template>

      <p class="muted-text">
        开关对应同源 <code>/api/sales/demo/at-failure</code>。
        开启后，销售订单确认会在库存预占成功后、销售提交前受控失败，用于演示 Seata AT 回滚；
        仅演示环境生效，失败会返回真实错误和 traceId，不会伪造成功。
      </p>

      <ApiErrorAlert
        v-if="faultError"
        :error="faultError"
        title="故障注入状态读取或保存失败"
        class="dialog-error"
      >
        <template #actions>
          <ElButton size="small" :loading="faultLoading" @click="loadFaultState">
            重新读取状态
          </ElButton>
        </template>
      </ApiErrorAlert>

      <div class="fault-actions">
        <ElButton
          v-if="faultEnabled === false && !faultError"
          type="danger"
          plain
          :loading="faultSaving"
          @click="toggleFault"
        >
          开启故障注入
        </ElButton>
        <ElButton
          v-else-if="faultEnabled === true && !faultError"
          type="success"
          plain
          :loading="faultSaving"
          @click="toggleFault"
        >
          关闭故障注入
        </ElButton>
        <ElButton
          v-else
          :loading="faultLoading"
          :disabled="faultSaving"
          @click="loadFaultState"
        >
          重新读取状态
        </ElButton>
        <span class="muted-text">
          动作后会重新读取故障状态、订单列表和库存汇总。
        </span>
      </div>

      <div v-if="canReadStock" class="fault-summary">
        <div class="summary-heading">
          <span>库存汇总</span>
          <ElButton link type="primary" :loading="stockSummaryLoading" @click="loadStockSummary">
            刷新
          </ElButton>
        </div>
        <ApiErrorAlert
          v-if="stockSummaryError"
          :error="stockSummaryError"
          title="库存汇总加载失败"
        >
          <template #actions>
            <ElButton size="small" :loading="stockSummaryLoading" @click="loadStockSummary">
              重试
            </ElButton>
          </template>
        </ApiErrorAlert>
        <div v-else v-loading="stockSummaryLoading" class="summary-grid summary-grid-compact">
          <div class="summary-card">
            <span class="summary-label">在手量</span>
            <span class="summary-value">
              {{ stockSummary ? formatQuantity(stockSummary.onHandQty) : '-' }}
            </span>
          </div>
          <div class="summary-card">
            <span class="summary-label">预占量</span>
            <span class="summary-value">
              {{ stockSummary ? formatQuantity(stockSummary.reservedQty) : '-' }}
            </span>
          </div>
          <div class="summary-card">
            <span class="summary-label">可用量</span>
            <span class="summary-value">
              {{ stockSummary ? formatQuantity(stockSummary.availableQty) : '-' }}
            </span>
          </div>
        </div>
      </div>
    </ElCard>

    <ElCard class="data-card">
      <div class="toolbar">
        <div class="toolbar-fields">
          <ElInput
            v-model="keyword"
            class="keyword-input"
            clearable
            placeholder="搜索订单号"
            @keyup.enter="search"
          />
          <RemoteEntitySelect
            v-if="canReadCustomer"
            v-model="customerId"
            entity="customer"
            placeholder="全部客户"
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

      <ApiErrorAlert v-if="loadError" :error="loadError" title="销售订单加载失败">
        <template #actions>
          <ElButton size="small" @click="loadOrders">重试</ElButton>
        </template>
      </ApiErrorAlert>

      <ElTable
        v-loading="loading"
        :data="rows"
        row-key="id"
        :empty-text="loadError ? '订单加载失败' : hasLoaded ? '暂无销售订单' : '正在加载销售订单'"
        class="data-table"
      >
        <ElTableColumn prop="orderNo" label="订单号" min-width="150">
          <template #default="{ row }"><code>{{ row.orderNo }}</code></template>
        </ElTableColumn>
        <ElTableColumn label="客户" min-width="190" show-overflow-tooltip>
          <template #default="{ row }">{{ orderCustomerLabel(row) }}</template>
        </ElTableColumn>
        <ElTableColumn label="状态" width="90">
          <template #default="{ row }">
            <ElTag :type="salesOrderStatusType(row.status)" effect="plain">
              {{ salesOrderStatusLabel(row.status) }}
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
              :loading="actionLoading === `confirm:${row.id}`"
              @click="changeOrderStatus(row, 'confirm')"
            >
              确认
            </ElButton>
            <ElButton
              v-if="row.status === 'CONFIRMED' && canShip"
              link
              type="warning"
              :loading="actionLoading === `ship:${row.id}`"
              @click="shipOrder(row)"
            >
              发货
            </ElButton>
            <ElButton
              v-if="(row.status === 'DRAFT' || row.status === 'CONFIRMED') && canWrite"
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
      <ApiErrorAlert v-if="formError" :error="formError" title="订单保存失败" />

      <ElForm
        ref="formRef"
        :model="form"
        :rules="rules"
        label-position="top"
        @submit.prevent
      >
        <ElRow :gutter="16">
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="客户" prop="customerId">
              <RemoteEntitySelect
                v-model="form.customerId"
                entity="customer"
                :fallback="customerFallback"
                :disabled="saving"
                placeholder="选择客户"
              />
            </ElFormItem>
          </ElCol>
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="发货仓库" prop="warehouseId">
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
      :title="`销售订单详情${detailRecord ? ` · ${detailRecord.orderNo}` : ''}`"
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
          v-if="activeShipment"
          :type="shipmentNoticeType"
          :closable="false"
          show-icon
          :title="shipmentNoticeTitle"
          class="dialog-error"
        >
          <p>
            指令 <code>{{ activeShipment.shipmentNo }}</code>，当前状态
            <ElTag :type="instructionStatusType(activeShipment.status)" effect="plain" size="small">
              {{ instructionStatusLabel(activeShipment.status) }}
            </ElTag>
            <span v-if="lastShipment">
              （受理接口 HTTP {{ lastShipment.httpStatus }}）
            </span>
          </p>
          <p v-if="activeShipment.status === 'PROCESSING'">
            <template v-if="lastShipment?.httpStatus === 202">
              HTTP 202 只表示指令已受理，尚未最终成功；页面每 3 秒自动刷新一次，
              最多持续约 2 分钟，也可随时手动刷新。
            </template>
            <template v-else>
              接口返回 HTTP {{ lastShipment?.httpStatus }}，当前状态仍为处理中；
              页面每 3 秒自动刷新一次，最多持续约 2 分钟，也可随时手动刷新。
            </template>
          </p>
          <p v-else-if="activeShipment.status === 'SUCCEEDED'">
            库存完成事件已处理，最终结果以当前指令状态为准。
          </p>
          <p v-else-if="activeShipment.status === 'FAILED'">
            失败原因：{{ activeShipment.failureReason ?? '后端未返回失败原因' }}
          </p>
          <p>
            requestId：<code>{{ textValue(activeShipment.requestId) }}</code>
            · eventId：<code>{{ textValue(activeShipment.eventId) }}</code>
          </p>
          <p class="muted-text">
            创建时间 {{ formatDateTime(activeShipment.createdAt) }} ·
            更新时间 {{ formatDateTime(activeShipment.updatedAt) }}
          </p>
        </ElAlert>

        <ElDescriptions :column="2" border>
          <ElDescriptionsItem label="订单号">{{ detailRecord.orderNo }}</ElDescriptionsItem>
          <ElDescriptionsItem label="状态">
            <ElTag :type="salesOrderStatusType(detailRecord.status)" effect="plain">
              {{ salesOrderStatusLabel(detailRecord.status) }}
            </ElTag>
          </ElDescriptionsItem>
          <ElDescriptionsItem label="客户">
            {{ detailRecord.customerCode }} · {{ detailRecord.customerName }}
          </ElDescriptionsItem>
          <ElDescriptionsItem label="仓库">
            {{ detailRecord.warehouseCode ?? `#${detailRecord.warehouseId}` }}
          </ElDescriptionsItem>
          <ElDescriptionsItem label="商机 ID">
            {{ detailRecord.opportunityId ?? '-' }}
          </ElDescriptionsItem>
          <ElDescriptionsItem label="当前发货指令">
            {{ currentShipmentLabel }}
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
          v-if="shipmentHistoryError"
          :error="shipmentHistoryError"
          title="发货历史加载失败"
          class="detail-lines"
        >
          <template #actions>
            <ElButton
              size="small"
              :loading="shipmentHistoryLoading"
              @click="loadShipmentHistory(detailRecord.id)"
            >
              重试
            </ElButton>
          </template>
        </ApiErrorAlert>

        <InstructionHistory
          title="发货历史"
          :records="shipmentInstructions"
          :loading="shipmentHistoryLoading"
          :refreshing-id="shipmentRefreshingId"
          empty-text="该订单还没有发货指令"
          class="detail-lines"
          @refresh="refreshShipment"
          @refresh-all="loadShipmentHistory(detailRecord.id)"
        />
      </template>

      <template #footer>
        <ElButton @click="detailVisible = false">关闭</ElButton>
        <ElButton
          v-if="detailRecord?.status === 'CONFIRMED' && canShip"
          type="warning"
          :loading="actionLoading === `ship:${detailRecord.id}`"
          @click="shipOrder(detailRecord)"
        >
          发货
        </ElButton>
      </template>
    </ElDialog>
  </section>
</template>
