<script setup lang="ts">
import { computed, onMounted, reactive, ref } from 'vue'
import {
  ElAlert,
  ElButton,
  ElCol,
  ElDatePicker,
  ElDescriptions,
  ElDescriptionsItem,
  ElDialog,
  ElForm,
  ElFormItem,
  ElInput,
  ElInputNumber,
  ElMessage,
  ElOption,
  ElPagination,
  ElRow,
  ElSelect,
  ElTable,
  ElTableColumn,
  ElTag,
} from 'element-plus'
import {
  financeBalance,
  financeParty,
  financeRecordNo,
  financeSourceNo,
  getPayable,
  getReceivable,
  listPayables,
  listReceivables,
  listSettlements,
  settlePayable,
  settleReceivable,
  type FinanceQuery,
  type FinanceRecord,
  type SettlementPayload,
  type SettlementRecord,
} from '../../api/accounting'
import { toApiError, type ApiError } from '../../api/errors'
import ApiErrorAlert from '../ApiErrorAlert.vue'
import {
  formatDateTime,
  formatMoney,
  textValue,
} from '../../utils/format'
import {
  createIdempotencyKey,
  shouldRotateIdempotencyKey,
} from '../../utils/idempotency'
import { notifyApiError } from '../../utils/notify'
import {
  financeStatusLabel,
  financeStatusType,
  settlementMethodLabel,
  settlementMethodOptions,
} from '../../utils/status'

type LedgerKind = 'receivable' | 'payable'

const props = withDefaults(
  defineProps<{
    kind: LedgerKind
    canWrite?: boolean
  }>(),
  {
    canWrite: false,
  },
)

const statusOptions = [
  { label: '未核销', value: 'OPEN' },
  { label: '部分核销', value: 'PARTIALLY_SETTLED' },
  { label: '已结清', value: 'SETTLED' },
]

const sortOptions = [
  { label: '创建时间（新→旧）', value: 'createdAt,desc' },
  { label: '创建时间（旧→新）', value: 'createdAt,asc' },
]

const settlementTypes = settlementMethodOptions()

const isReceivable = computed(() => props.kind === 'receivable')
const actionLabel = computed(() => (isReceivable.value ? '收款' : '付款'))
const settlementType = computed(() => (isReceivable.value ? 'RECEIPT' : 'PAYMENT'))
const partyHeading = computed(() => (isReceivable.value ? '客户' : '供应商'))
const sourceHeading = computed(() => (isReceivable.value ? '销售订单' : '采购订单'))

const rows = ref<FinanceRecord[]>([])
const total = ref(0)
const page = ref(1)
const size = ref(10)
const keyword = ref('')
const statusFilter = ref('')
const sort = ref(sortOptions[0].value)
const loading = ref(false)
const loadError = ref<ApiError | null>(null)
const hasLoaded = ref(false)

const detailVisible = ref(false)
const detail = ref<FinanceRecord | null>(null)
const detailLoading = ref(false)
const detailLoadingId = ref<number | null>(null)
const detailError = ref<ApiError | null>(null)

const settlements = ref<SettlementRecord[]>([])
const settlementsLoading = ref(false)
const settlementsError = ref<ApiError | null>(null)

const settlementForm = reactive({
  amount: 0,
  method: 'BANK_TRANSFER',
  paidAt: '',
  remark: '',
})
const settlementFormError = ref('')
const settlementError = ref<ApiError | null>(null)
const settling = ref(false)
const settlementKey = ref('')

const detailBalance = computed(() =>
  detail.value ? financeBalance(detail.value) : 0,
)

const sourceInstructionId = computed<number | null>(() => {
  const record = detail.value
  if (!record) {
    return null
  }
  return 'sourceShipmentId' in record ? record.sourceShipmentId : record.sourceReceiptId
})

const canSettle = computed(
  () =>
    props.canWrite &&
    detail.value !== null &&
    detail.value.status !== 'SETTLED' &&
    detailBalance.value > 0,
)

onMounted(() => {
  void loadList()
})

function query(): FinanceQuery {
  return {
    page: page.value,
    size: size.value,
    keyword: keyword.value,
    status: statusFilter.value || undefined,
    sort: sort.value,
  }
}

async function loadList(): Promise<void> {
  loading.value = true
  loadError.value = null
  try {
    const result = isReceivable.value
      ? await listReceivables(query())
      : await listPayables(query())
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
  void loadList()
}

function resetFilters(): void {
  keyword.value = ''
  statusFilter.value = ''
  sort.value = sortOptions[0].value
  page.value = 1
  void loadList()
}

function handleCurrentChange(): void {
  void loadList()
}

function handleSizeChange(): void {
  page.value = 1
  void loadList()
}

function rowNo(value: unknown): string {
  return financeRecordNo(value as FinanceRecord)
}

function rowSourceNo(value: unknown): string {
  return financeSourceNo(value as FinanceRecord)
}

function rowParty(value: unknown): string {
  return financeParty(value as FinanceRecord)
}

function loadRecord(id: number): Promise<FinanceRecord> {
  return isReceivable.value ? getReceivable(id) : getPayable(id)
}

function submitSettlementRequest(
  id: number,
  payload: SettlementPayload,
  idempotencyKey: string,
): Promise<SettlementRecord> {
  return isReceivable.value
    ? settleReceivable(id, payload, idempotencyKey)
    : settlePayable(id, payload, idempotencyKey)
}

async function openDetail(row: unknown): Promise<void> {
  const target = row as FinanceRecord
  detailLoadingId.value = target.id
  detail.value = target
  detailVisible.value = true
  resetSettlementForm()
  await refreshDetail(target.id)
  detailLoadingId.value = null
}

async function refreshDetail(id: number): Promise<void> {
  detailLoading.value = true
  detailError.value = null
  try {
    const record = await loadRecord(id)
    detail.value = record
    resetSettlementForm()
    await loadSettlements(record)
  } catch (error) {
    detailError.value = toApiError(error)
    notifyApiError(error)
  } finally {
    detailLoading.value = false
  }
}

async function loadSettlements(record: FinanceRecord): Promise<void> {
  if (Array.isArray(record.settlements)) {
    settlements.value = record.settlements
    settlementsError.value = null
    return
  }
  settlementsLoading.value = true
  settlementsError.value = null
  try {
    const result = await listSettlements({
      page: 1,
      size: 100,
      targetId: record.id,
      settlementType: settlementType.value,
      sort: 'createdAt,desc',
    })
    settlements.value = result.content.filter(
      (item) =>
        (!item.targetId || item.targetId === record.id) &&
        (!item.settlementType || item.settlementType === settlementType.value),
    )
  } catch (error) {
    settlementsError.value = toApiError(error)
  } finally {
    settlementsLoading.value = false
  }
}

function resetSettlementForm(): void {
  settlementForm.amount = detailBalance.value > 0 ? detailBalance.value : 0
  settlementForm.method = 'BANK_TRANSFER'
  settlementForm.paidAt = ''
  settlementForm.remark = ''
  settlementFormError.value = ''
  settlementError.value = null
  settlementKey.value = createIdempotencyKey()
}

function handleDetailClosed(): void {
  detail.value = null
  detailError.value = null
  settlements.value = []
  settlementsError.value = null
  settlementFormError.value = ''
  settlementError.value = null
  settlementKey.value = ''
}

async function submitSettlement(): Promise<void> {
  if (settling.value) {
    return
  }
  const record = detail.value
  if (!record) {
    return
  }
  settlementFormError.value = ''
  settlementError.value = null
  const amount = Number(settlementForm.amount)
  if (!Number.isFinite(amount) || amount <= 0) {
    settlementFormError.value = '核销金额必须大于 0。'
    return
  }
  if (amount > detailBalance.value + 0.0001) {
    settlementFormError.value = `核销金额不能超过当前余额 ${formatMoney(detailBalance.value)}。`
    return
  }
  if (!settlementForm.method.trim()) {
    settlementFormError.value = '请选择或填写结算方式。'
    return
  }
  if (settlementForm.method.trim().length > 32) {
    settlementFormError.value = '结算方式不能超过 32 个字符。'
    return
  }
  if (settlementForm.remark.length > 500) {
    settlementFormError.value = '备注不能超过 500 个字符。'
    return
  }
  let paidAt: string | null = null
  if (settlementForm.paidAt) {
    const parsed = new Date(settlementForm.paidAt)
    if (Number.isNaN(parsed.getTime())) {
      settlementFormError.value = '收付款时间格式不正确。'
      return
    }
    paidAt = parsed.toISOString()
  }
  if (!settlementKey.value) {
    settlementKey.value = createIdempotencyKey()
  }
  const payload: SettlementPayload = {
    amount,
    method: settlementForm.method.trim(),
    paidAt,
    remark: settlementForm.remark.trim() || null,
  }
  settling.value = true
  try {
    await submitSettlementRequest(record.id, payload, settlementKey.value)
    ElMessage.success(`${actionLabel.value}登记成功`)
    settlementKey.value = ''
    await refreshDetail(record.id)
    await loadList()
  } catch (error) {
    const apiError = toApiError(error)
    settlementError.value = apiError
    notifyApiError(error)
    if (shouldRotateIdempotencyKey(apiError)) {
      settlementKey.value = createIdempotencyKey()
    }
    if (apiError.status === 409) {
      await refreshDetail(record.id)
      await loadList()
    }
  } finally {
    settling.value = false
  }
}
</script>

<template>
  <div>
    <div class="toolbar">
      <div class="toolbar-fields">
        <ElInput
          v-model="keyword"
          class="keyword-input"
          clearable
          placeholder="搜索单据号或来源单号"
          @keyup.enter="search"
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

    <ApiErrorAlert v-if="loadError" :error="loadError" title="财务单据加载失败">
      <template #actions>
        <ElButton size="small" @click="loadList">重试</ElButton>
      </template>
    </ApiErrorAlert>

    <ElTable
      v-loading="loading"
      :data="rows"
      row-key="id"
      :empty-text="loadError ? '财务单据加载失败' : hasLoaded ? '暂无财务单据' : '正在加载财务单据'"
      class="data-table"
    >
      <ElTableColumn label="单据号" min-width="160">
        <template #default="{ row }"><code>{{ rowNo(row) }}</code></template>
      </ElTableColumn>
      <ElTableColumn :label="sourceHeading" min-width="150">
        <template #default="{ row }"><code>{{ rowSourceNo(row) }}</code></template>
      </ElTableColumn>
      <ElTableColumn :label="partyHeading" min-width="190" show-overflow-tooltip>
        <template #default="{ row }">{{ rowParty(row) }}</template>
      </ElTableColumn>
      <ElTableColumn label="原始金额" width="130">
        <template #default="{ row }">{{ formatMoney(row.originalAmount) }}</template>
      </ElTableColumn>
      <ElTableColumn label="已核销" width="130">
        <template #default="{ row }">{{ formatMoney(row.settledAmount) }}</template>
      </ElTableColumn>
      <ElTableColumn label="余额" width="130">
        <template #default="{ row }">{{ formatMoney(row.balance) }}</template>
      </ElTableColumn>
      <ElTableColumn label="状态" width="100">
        <template #default="{ row }">
          <ElTag :type="financeStatusType(row.status)" effect="plain">
            {{ financeStatusLabel(row.status) }}
          </ElTag>
        </template>
      </ElTableColumn>
      <ElTableColumn prop="version" label="版本" width="80" />
      <ElTableColumn label="更新时间" width="175">
        <template #default="{ row }">{{ formatDateTime(row.updatedAt) }}</template>
      </ElTableColumn>
      <ElTableColumn label="操作" width="150" fixed="right">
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
            v-if="canWrite && row.status !== 'SETTLED' && Number(row.balance) > 0"
            link
            type="success"
            @click="openDetail(row)"
          >
            {{ actionLabel }}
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

    <ElDialog
      v-model="detailVisible"
      :title="
        detail
          ? `${isReceivable ? '应收' : '应付'}详情 · ${financeRecordNo(detail)}`
          : '财务单据详情'
      "
      width="min(1020px, 96vw)"
      @closed="handleDetailClosed"
    >
      <div v-loading="detailLoading">
        <ApiErrorAlert v-if="detailError" :error="detailError" title="财务单据详情加载失败">
          <template #actions>
            <ElButton v-if="detail" size="small" @click="refreshDetail(detail.id)">
              重试
            </ElButton>
          </template>
        </ApiErrorAlert>

        <template v-if="detail">
          <ElDescriptions :column="2" border>
            <ElDescriptionsItem label="单据号">{{ financeRecordNo(detail) }}</ElDescriptionsItem>
            <ElDescriptionsItem label="状态">
              <ElTag :type="financeStatusType(detail.status)" effect="plain">
                {{ financeStatusLabel(detail.status) }}
              </ElTag>
            </ElDescriptionsItem>
            <ElDescriptionsItem :label="sourceHeading">
              {{ financeSourceNo(detail) }}
            </ElDescriptionsItem>
            <ElDescriptionsItem :label="partyHeading">{{ financeParty(detail) }}</ElDescriptionsItem>
            <ElDescriptionsItem label="来源事件">
              <code>{{ textValue(detail.sourceEventId) }}</code>
            </ElDescriptionsItem>
            <ElDescriptionsItem label="来源指令 ID">
              {{ sourceInstructionId ?? '-' }}
            </ElDescriptionsItem>
            <ElDescriptionsItem label="原始金额">
              {{ formatMoney(detail.originalAmount) }}
            </ElDescriptionsItem>
            <ElDescriptionsItem label="已核销">
              {{ formatMoney(detail.settledAmount) }}
            </ElDescriptionsItem>
            <ElDescriptionsItem label="未核销余额">
              {{ formatMoney(detailBalance) }}
            </ElDescriptionsItem>
            <ElDescriptionsItem label="版本">{{ detail.version }}</ElDescriptionsItem>
            <ElDescriptionsItem label="创建时间">
              {{ formatDateTime(detail.createdAt) }}
            </ElDescriptionsItem>
            <ElDescriptionsItem label="更新时间">
              {{ formatDateTime(detail.updatedAt) }}
            </ElDescriptionsItem>
          </ElDescriptions>

          <div v-if="canSettle" class="line-editor">
            <div class="line-editor-heading">
              <div>
                <strong>{{ actionLabel }}登记</strong>
                <span class="muted-text">
                  可多次登记；金额必须大于 0 且不超过余额，服务端按版本和余额做条件更新。
                </span>
              </div>
            </div>

            <ApiErrorAlert
              v-if="settlementError"
              :error="settlementError"
              :title="`${actionLabel}登记失败`"
            />

            <ElAlert
              v-if="settlementFormError"
              :title="settlementFormError"
              type="error"
              :closable="false"
              show-icon
              class="dialog-error"
            />

            <ElForm label-position="top" @submit.prevent>
              <ElRow :gutter="16">
                <ElCol :xs="24" :sm="8">
                  <ElFormItem label="金额" required>
                    <ElInputNumber
                      v-model="settlementForm.amount"
                      :min="0.01"
                      :max="detailBalance"
                      :step="0.01"
                      :precision="2"
                      :disabled="settling"
                      controls-position="right"
                      class="full-width"
                    />
                  </ElFormItem>
                </ElCol>
                <ElCol :xs="24" :sm="8">
                  <ElFormItem label="结算方式" required>
                    <ElSelect
                      v-model="settlementForm.method"
                      :disabled="settling"
                      filterable
                      allow-create
                      default-first-option
                      class="full-width"
                    >
                      <ElOption
                        v-for="option in settlementTypes"
                        :key="option.value"
                        :label="option.label"
                        :value="option.value"
                      />
                    </ElSelect>
                  </ElFormItem>
                </ElCol>
                <ElCol :xs="24" :sm="8">
                  <ElFormItem label="收付款时间（可空）">
                    <ElDatePicker
                      v-model="settlementForm.paidAt"
                      type="datetime"
                      value-format="YYYY-MM-DDTHH:mm:ss"
                      :disabled="settling"
                      placeholder="留空由服务端取当前时间"
                      class="full-width"
                    />
                  </ElFormItem>
                </ElCol>
                <ElCol :span="24">
                  <ElFormItem label="备注（可空）">
                    <ElInput
                      v-model="settlementForm.remark"
                      type="textarea"
                      :rows="2"
                      maxlength="500"
                      show-word-limit
                      :disabled="settling"
                      placeholder="例如：银行流水号或说明"
                    />
                  </ElFormItem>
                </ElCol>
              </ElRow>
            </ElForm>

            <div class="fault-actions">
              <ElButton type="primary" :loading="settling" @click="submitSettlement">
                提交{{ actionLabel }}
              </ElButton>
              <span class="muted-text">
                当前余额 {{ formatMoney(detailBalance) }}，成功后自动刷新余额和结算记录。
              </span>
            </div>
          </div>

          <div class="line-editor">
            <div class="line-editor-heading">
              <div>
                <strong>结算记录</strong>
                <span class="muted-text">按核销时间倒序展示，包含 requestId 便于对照幂等记录。</span>
              </div>
              <ElButton
                size="small"
                :loading="settlementsLoading"
                @click="detail && loadSettlements(detail)"
              >
                刷新
              </ElButton>
            </div>

            <ApiErrorAlert
              v-if="settlementsError"
              :error="settlementsError"
              title="结算记录加载失败"
            >
              <template #actions>
                <ElButton
                  size="small"
                  :loading="settlementsLoading"
                  @click="detail && loadSettlements(detail)"
                >
                  重试
                </ElButton>
              </template>
            </ApiErrorAlert>

            <ElTable
              v-loading="settlementsLoading"
              :data="settlements"
              size="small"
              row-key="id"
              empty-text="暂无结算记录"
            >
              <ElTableColumn label="结算单号" min-width="150">
                <template #default="{ row }"><code>{{ textValue(row.settlementNo) }}</code></template>
              </ElTableColumn>
              <ElTableColumn label="金额" width="120">
                <template #default="{ row }">{{ formatMoney(row.amount) }}</template>
              </ElTableColumn>
              <ElTableColumn label="方式" width="100">
                <template #default="{ row }">{{ settlementMethodLabel(row.method) }}</template>
              </ElTableColumn>
              <ElTableColumn label="收付款时间" width="170">
                <template #default="{ row }">{{ formatDateTime(row.paidAt) }}</template>
              </ElTableColumn>
              <ElTableColumn label="requestId" min-width="210" show-overflow-tooltip>
                <template #default="{ row }"><code>{{ textValue(row.requestId) }}</code></template>
              </ElTableColumn>
              <ElTableColumn label="备注" min-width="140" show-overflow-tooltip>
                <template #default="{ row }">{{ textValue(row.remark) }}</template>
              </ElTableColumn>
              <ElTableColumn label="创建时间" width="170">
                <template #default="{ row }">{{ formatDateTime(row.createdAt) }}</template>
              </ElTableColumn>
            </ElTable>
          </div>
        </template>
      </div>

      <template #footer>
        <ElButton @click="detailVisible = false">关闭</ElButton>
      </template>
    </ElDialog>
  </div>
</template>
