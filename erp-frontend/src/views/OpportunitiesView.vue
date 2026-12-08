<script setup lang="ts">
import { computed, nextTick, onMounted, reactive, ref } from 'vue'
import {
  ElAlert,
  ElButton,
  ElCard,
  ElCol,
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
  ElTag,
} from 'element-plus'
import type { FormInstance, FormRules } from 'element-plus'
import {
  convertOpportunity,
  createOpportunity,
  getOpportunity,
  listOpportunities,
  loseOpportunity,
  updateOpportunity,
  winOpportunity,
  type OpportunityPayload,
  type OpportunityRecord,
} from '../api/crm'
import { toApiError, type ApiError } from '../api/errors'
import { customerApi } from '../api/masterdata'
import ApiErrorAlert from '../components/ApiErrorAlert.vue'
import OrderLinesEditor from '../components/sales/OrderLinesEditor.vue'
import RemoteEntitySelect from '../components/selects/RemoteEntitySelect.vue'
import type { EntityOption } from '../components/selects/types'
import { useAuthStore } from '../stores/auth'
import { formatDateTime, formatMoney } from '../utils/format'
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
import {
  opportunityStatusLabel,
  opportunityStatusType,
} from '../utils/status'

const statusOptions = [
  { label: '开放', value: 'OPEN' },
  { label: '赢单', value: 'WON' },
  { label: '输单', value: 'LOST' },
]

const sortOptions = [
  { label: '创建时间（新→旧）', value: 'createdAt,desc' },
  { label: '创建时间（旧→新）', value: 'createdAt,asc' },
]

const auth = useAuthStore()
const canWrite = computed(() => auth.hasAuthority('crm:opportunity:write'))
const canReadCustomer = computed(() => auth.hasAuthority('crm:customer:read'))

const rows = ref<OpportunityRecord[]>([])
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

const customerCatalog = ref<Record<number, { code: string; name: string }>>({})

const dialogVisible = ref(false)
const dialogMode = ref<'create' | 'edit'>('create')
const editing = ref<OpportunityRecord | null>(null)
const detailLoadingId = ref<number | null>(null)
const formRef = ref<FormInstance | null>(null)
const form = reactive({
  code: '',
  name: '',
  customerId: null as number | null,
  expectedAmount: 0,
})
const formError = ref<ApiError | null>(null)
const saving = ref(false)
const saveKey = ref('')

const actionLoading = ref<string | null>(null)
const actionKeys = new Map<string, string>()

const convertVisible = ref(false)
const convertTarget = ref<OpportunityRecord | null>(null)
const convertWarehouseId = ref<number | null>(null)
const convertLines = ref<OrderLineDraft[]>([createOrderLineDraft()])
const convertError = ref<ApiError | null>(null)
const convertLineError = ref('')
const convertSaving = ref(false)
const convertKey = ref('')

const dialogTitle = computed(() =>
  dialogMode.value === 'create' ? '新建商机' : '编辑商机',
)

const customerFallback = computed<EntityOption | null>(() => {
  const target = editing.value
  if (!target) {
    return null
  }
  const cached = customerCatalog.value[target.customerId]
  return {
    id: target.customerId,
    code: target.customerCode ?? cached?.code ?? null,
    name: target.customerName ?? cached?.name ?? null,
  }
})

function validateExpectedAmount(
  _rule: unknown,
  value: unknown,
  callback: (error?: Error) => void,
): void {
  const number = Number(value)
  if (!Number.isFinite(number) || number < 0) {
    callback(new Error('预计金额不能小于 0'))
    return
  }
  callback()
}

const rules: FormRules = {
  code: [
    { required: true, message: '请输入商机编码', trigger: 'blur' },
    { max: 64, message: '商机编码不能超过 64 个字符', trigger: 'blur' },
  ],
  name: [
    { required: true, message: '请输入商机名称', trigger: 'blur' },
    { max: 160, message: '商机名称不能超过 160 个字符', trigger: 'blur' },
  ],
  customerId: [{ required: true, message: '请选择客户', trigger: 'change' }],
  expectedAmount: [{ validator: validateExpectedAmount, trigger: 'change' }],
}

onMounted(() => {
  void loadOpportunities()
  if (canReadCustomer.value) {
    void loadCustomerCatalog()
  }
})

async function loadCustomerCatalog(): Promise<void> {
  if (!canReadCustomer.value) {
    return
  }
  try {
    const result = await customerApi.list({
      page: 1,
      size: 100,
      sort: 'code,asc',
    })
    const catalog: Record<number, { code: string; name: string }> = {}
    for (const customer of result.content) {
      catalog[customer.id] = { code: customer.code, name: customer.name }
    }
    customerCatalog.value = catalog
  } catch (error) {
    notifyApiError(error)
  }
}

async function loadOpportunities(): Promise<void> {
  loading.value = true
  loadError.value = null
  try {
    const result = await listOpportunities({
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
  void loadOpportunities()
}

function resetFilters(): void {
  keyword.value = ''
  statusFilter.value = ''
  customerId.value = null
  sort.value = sortOptions[0].value
  page.value = 1
  void loadOpportunities()
}

function handleCurrentChange(): void {
  void loadOpportunities()
}

function handleSizeChange(): void {
  page.value = 1
  void loadOpportunities()
}

function customerLabel(value: unknown): string {
  const row = value as OpportunityRecord
  const code = row.customerCode ?? customerCatalog.value[row.customerId]?.code
  const name = row.customerName ?? customerCatalog.value[row.customerId]?.name
  if (code && name) {
    return `${code} · ${name}`
  }
  return name ?? code ?? `客户 #${row.customerId}`
}

function openCreate(): void {
  dialogMode.value = 'create'
  editing.value = null
  form.code = ''
  form.name = ''
  form.customerId = null
  form.expectedAmount = 0
  formError.value = null
  saveKey.value = createIdempotencyKey()
  dialogVisible.value = true
  void nextTick(() => formRef.value?.clearValidate())
}

async function openEdit(row: unknown): Promise<void> {
  const target = row as OpportunityRecord
  if (target.status !== 'OPEN') {
    ElMessage.warning('只有开放状态的商机可以编辑')
    return
  }
  detailLoadingId.value = target.id
  try {
    const detail = await getOpportunity(target.id)
    if (detail.status !== 'OPEN') {
      ElMessage.warning('该商机已不是开放状态，不能编辑')
      return
    }
    dialogMode.value = 'edit'
    editing.value = detail
    form.code = detail.code
    form.name = detail.name
    form.customerId = detail.customerId
    form.expectedAmount = Number(detail.expectedAmount)
    formError.value = null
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
  if (!formInstance || form.customerId === null) {
    return
  }
  const valid = await formInstance.validate().catch(() => false)
  if (!valid) {
    return
  }
  const payload: OpportunityPayload = {
    code: form.code.trim(),
    name: form.name.trim(),
    customerId: form.customerId,
    expectedAmount: form.expectedAmount,
  }
  if (dialogMode.value === 'edit') {
    payload.version = editing.value?.version
  }
  saving.value = true
  formError.value = null
  try {
    if (dialogMode.value === 'create') {
      await createOpportunity(payload, saveKey.value)
      ElMessage.success('商机创建成功')
    } else if (editing.value) {
      await updateOpportunity(editing.value.id, payload, saveKey.value)
      ElMessage.success('商机保存成功')
    }
    saveKey.value = ''
    dialogVisible.value = false
    await loadOpportunities()
  } catch (error) {
    formError.value = toApiError(error)
    notifyApiError(error)
    if (shouldRotateIdempotencyKey(formError.value)) {
      saveKey.value = createIdempotencyKey()
    }
    if (formError.value.status === 409) {
      await loadOpportunities()
    }
  } finally {
    saving.value = false
  }
}

function handleDialogClosed(): void {
  formRef.value?.clearValidate()
  formError.value = null
  saveKey.value = ''
  saving.value = false
}

async function changeStatus(
  row: unknown,
  action: 'win' | 'lose',
): Promise<void> {
  const target = row as OpportunityRecord
  const actionName = action === 'win' ? '赢单' : '输单'
  try {
    await ElMessageBox.confirm(
      `确认将商机 ${target.code} ${actionName}？该状态操作不可回退。`,
      `${actionName}商机`,
      {
        confirmButtonText: `确认${actionName}`,
        cancelButtonText: '取消',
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
    if (action === 'win') {
      await winOpportunity(target.id, key)
    } else {
      await loseOpportunity(target.id, key)
    }
    actionKeys.delete(mapKey)
    ElMessage.success(`商机已${actionName}`)
    await loadOpportunities()
  } catch (error) {
    const apiError = notifyApiError(error)
    if (shouldRotateIdempotencyKey(apiError)) {
      actionKeys.delete(mapKey)
    }
    if (apiError.status === 409) {
      await loadOpportunities()
    }
  } finally {
    actionLoading.value = null
  }
}

async function openConvert(row: unknown): Promise<void> {
  const target = row as OpportunityRecord
  if (target.status !== 'OPEN' && target.status !== 'WON') {
    ElMessage.warning('只有开放或已赢单的商机可以转销售订单')
    return
  }
  detailLoadingId.value = target.id
  try {
    const detail = await getOpportunity(target.id)
    if (detail.status !== 'OPEN' && detail.status !== 'WON') {
      ElMessage.warning('该商机当前状态不能转销售订单')
      return
    }
    convertTarget.value = detail
    convertWarehouseId.value = null
    convertLines.value = [createOrderLineDraft()]
    convertError.value = null
    convertLineError.value = ''
    convertKey.value = createIdempotencyKey()
    convertVisible.value = true
  } catch (error) {
    notifyApiError(error)
  } finally {
    detailLoadingId.value = null
  }
}

async function submitConvert(): Promise<void> {
  if (convertSaving.value) {
    return
  }
  const target = convertTarget.value
  if (!target) {
    return
  }
  if (convertWarehouseId.value === null) {
    convertLineError.value = '请选择发货仓库。'
    return
  }
  const lineMessage = validateOrderLines(convertLines.value)
  if (lineMessage) {
    convertLineError.value = lineMessage
    return
  }
  const payload = {
    warehouseId: convertWarehouseId.value,
    version: target.version,
    lines: convertLines.value.map((line) => ({
      itemId: line.itemId as number,
      quantity: line.quantity,
      unitPrice: line.unitPrice,
    })),
  }
  convertSaving.value = true
  convertError.value = null
  try {
    const order = await convertOpportunity(target.id, payload, convertKey.value)
    convertKey.value = ''
    convertVisible.value = false
    ElMessage.success(`已创建销售订单 ${order.orderNo}`)
    await loadOpportunities()
  } catch (error) {
    convertError.value = toApiError(error)
    notifyApiError(error)
    if (shouldRotateIdempotencyKey(convertError.value)) {
      convertKey.value = createIdempotencyKey()
    }
  } finally {
    convertSaving.value = false
  }
}

function handleConvertClosed(): void {
  convertTarget.value = null
  convertError.value = null
  convertLineError.value = ''
  convertKey.value = ''
  convertSaving.value = false
  convertLines.value = [createOrderLineDraft()]
}
</script>

<template>
  <section class="page">
    <div class="page-heading">
      <div>
        <h1>商机管理</h1>
        <p>
          商机从开放状态赢单或输单；开放或已赢未转单的商机可转销售草稿单。
          转单后订单状态、库存和金额以销售订单页面为准。
        </p>
      </div>
      <ElButton v-if="canWrite" type="primary" @click="openCreate">新建商机</ElButton>
    </div>

    <ElCard class="data-card">
      <div class="toolbar">
        <div class="toolbar-fields">
          <ElInput
            v-model="keyword"
            class="keyword-input"
            clearable
            placeholder="搜索商机编码或名称"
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

      <ApiErrorAlert v-if="loadError" :error="loadError" title="商机列表加载失败">
        <template #actions>
          <ElButton size="small" @click="loadOpportunities">重试</ElButton>
        </template>
      </ApiErrorAlert>

      <ElTable
        v-loading="loading"
        :data="rows"
        row-key="id"
        :empty-text="loadError ? '商机加载失败' : hasLoaded ? '暂无商机数据' : '正在加载商机'"
        class="data-table"
      >
        <ElTableColumn prop="code" label="商机编码" min-width="130">
          <template #default="{ row }"><code>{{ row.code }}</code></template>
        </ElTableColumn>
        <ElTableColumn prop="name" label="商机名称" min-width="180" show-overflow-tooltip />
        <ElTableColumn label="客户" min-width="190" show-overflow-tooltip>
          <template #default="{ row }">{{ customerLabel(row) }}</template>
        </ElTableColumn>
        <ElTableColumn label="预计金额" width="130">
          <template #default="{ row }">{{ formatMoney(row.expectedAmount) }}</template>
        </ElTableColumn>
        <ElTableColumn label="状态" width="90">
          <template #default="{ row }">
            <ElTag :type="opportunityStatusType(row.status)" effect="plain">
              {{ opportunityStatusLabel(row.status) }}
            </ElTag>
          </template>
        </ElTableColumn>
        <ElTableColumn prop="ownerId" label="负责人 ID" width="105" />
        <ElTableColumn prop="version" label="版本" width="80" />
        <ElTableColumn label="更新时间" width="175">
          <template #default="{ row }">{{ formatDateTime(row.updatedAt) }}</template>
        </ElTableColumn>
        <ElTableColumn v-if="canWrite" label="操作" width="280" fixed="right">
          <template #default="{ row }">
            <ElButton
              v-if="row.status === 'OPEN'"
              link
              type="primary"
              :loading="detailLoadingId === row.id"
              @click="openEdit(row)"
            >
              编辑
            </ElButton>
            <ElButton
              v-if="row.status === 'OPEN'"
              link
              type="success"
              :loading="actionLoading === `win:${row.id}`"
              @click="changeStatus(row, 'win')"
            >
              赢单
            </ElButton>
            <ElButton
              v-if="row.status === 'OPEN'"
              link
              type="danger"
              :loading="actionLoading === `lose:${row.id}`"
              @click="changeStatus(row, 'lose')"
            >
              输单
            </ElButton>
            <ElButton
              v-if="row.status === 'OPEN' || row.status === 'WON'"
              link
              type="primary"
              :loading="detailLoadingId === row.id"
              @click="openConvert(row)"
            >
              转订单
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
      width="min(620px, 94vw)"
      :close-on-click-modal="false"
      :close-on-press-escape="!saving"
      @closed="handleDialogClosed"
    >
      <ApiErrorAlert v-if="formError" :error="formError" title="商机保存失败" />

      <ElForm
        ref="formRef"
        :model="form"
        :rules="rules"
        label-position="top"
        @submit.prevent
      >
        <ElRow :gutter="16">
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="商机编码" prop="code">
              <ElInput v-model="form.code" maxlength="64" :disabled="saving" />
            </ElFormItem>
          </ElCol>
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="商机名称" prop="name">
              <ElInput v-model="form.name" maxlength="160" :disabled="saving" />
            </ElFormItem>
          </ElCol>
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="客户" prop="customerId">
              <RemoteEntitySelect
                v-if="canReadCustomer"
                v-model="form.customerId"
                entity="customer"
                :fallback="customerFallback"
                :disabled="saving"
                placeholder="选择客户"
              />
              <ElAlert
                v-else
                type="info"
                :closable="false"
                show-icon
                title="缺少客户查询权限"
              >
                当前账号缺少 crm:customer:read，无法查询或选择客户，本页不会主动请求客户列表。
              </ElAlert>
            </ElFormItem>
          </ElCol>
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="预计金额" prop="expectedAmount">
              <ElInputNumber
                v-model="form.expectedAmount"
                :min="0"
                :step="100"
                :precision="2"
                :disabled="saving"
                controls-position="right"
                class="full-width"
              />
            </ElFormItem>
          </ElCol>
        </ElRow>
      </ElForm>

      <template #footer>
        <ElButton :disabled="saving" @click="dialogVisible = false">取消</ElButton>
        <ElButton type="primary" :loading="saving" @click="submit">保存</ElButton>
      </template>
    </ElDialog>

    <ElDialog
      v-model="convertVisible"
      title="商机转销售订单"
      width="min(900px, 96vw)"
      :close-on-click-modal="false"
      :close-on-press-escape="!convertSaving"
      @closed="handleConvertClosed"
    >
      <ApiErrorAlert v-if="convertError" :error="convertError" title="转单失败" />

      <ElAlert
        v-if="convertTarget"
        type="info"
        :closable="false"
        show-icon
        title="将创建一张销售草稿单"
      >
        商机 {{ convertTarget.code }} · {{ convertTarget.name }}，当前状态
        {{ opportunityStatusLabel(convertTarget.status) }}。订单创建后可在销售订单页面确认或取消。
      </ElAlert>

      <div class="dialog-form-section">
        <div class="form-label">发货仓库</div>
        <RemoteEntitySelect
          v-model="convertWarehouseId"
          entity="warehouse"
          :disabled="convertSaving"
          placeholder="选择仓库"
          @change="convertLineError = ''"
        />
      </div>

      <OrderLinesEditor
        v-model:lines="convertLines"
        :disabled="convertSaving"
        @changed="convertLineError = ''"
      />

      <ElAlert
        v-if="convertLineError"
        :title="convertLineError"
        type="error"
        :closable="false"
        show-icon
        class="line-error"
      />

      <template #footer>
        <ElButton :disabled="convertSaving" @click="convertVisible = false">取消</ElButton>
        <ElButton type="primary" :loading="convertSaving" @click="submitConvert">
          转为销售订单
        </ElButton>
      </template>
    </ElDialog>
  </section>
</template>
