<script setup lang="ts">
import { computed, nextTick, onMounted, reactive, ref } from 'vue'
import {
  ElAlert,
  ElButton,
  ElCard,
  ElDatePicker,
  ElDialog,
  ElForm,
  ElFormItem,
  ElInput,
  ElMessage,
  ElOption,
  ElPagination,
  ElSelect,
  ElTable,
  ElTableColumn,
} from 'element-plus'
import type { FormInstance, FormRules } from 'element-plus'
import {
  createFollowUp,
  listFollowUps,
  listOpportunities,
  type FollowUpRecord,
  type OpportunityRecord,
} from '../api/crm'
import { toApiError, type ApiError } from '../api/errors'
import { customerApi } from '../api/masterdata'
import ApiErrorAlert from '../components/ApiErrorAlert.vue'
import RemoteEntitySelect from '../components/selects/RemoteEntitySelect.vue'
import { useAuthStore } from '../stores/auth'
import { formatDateTime } from '../utils/format'
import {
  createIdempotencyKey,
  shouldRotateIdempotencyKey,
} from '../utils/idempotency'
import { notifyApiError } from '../utils/notify'

const auth = useAuthStore()
const canWrite = computed(() => auth.hasAuthority('crm:follow-up:write'))
const canReadCustomer = computed(() => auth.hasAuthority('crm:customer:read'))
const canReadOpportunity = computed(() => auth.hasAuthority('crm:opportunity:read'))

const rows = ref<FollowUpRecord[]>([])
const total = ref(0)
const page = ref(1)
const size = ref(10)
const customerId = ref<number | null>(null)
const opportunityId = ref<number | null>(null)
const loading = ref(false)
const loadError = ref<ApiError | null>(null)
const hasLoaded = ref(false)

const customerCatalog = ref<Record<number, { code: string; name: string }>>({})
const opportunityCatalog = ref<Record<number, { code: string; name: string }>>({})
const allOpportunities = ref<OpportunityRecord[]>([])
const opportunityOptions = ref<OpportunityRecord[]>([])

const dialogVisible = ref(false)
const formRef = ref<FormInstance | null>(null)
const form = reactive({
  customerId: null as number | null,
  opportunityId: null as number | null,
  content: '',
  followedAt: new Date() as Date | null,
})
const dialogOpportunityOptions = ref<OpportunityRecord[]>([])
const formError = ref<ApiError | null>(null)
const saving = ref(false)
const saveKey = ref('')

function validateContent(
  _rule: unknown,
  value: unknown,
  callback: (error?: Error) => void,
): void {
  if (typeof value !== 'string' || !value.trim()) {
    callback(new Error('请输入跟进内容'))
    return
  }
  callback()
}

const rules: FormRules = {
  customerId: [{ required: true, message: '请选择客户', trigger: 'change' }],
  content: [
    { max: 2000, message: '跟进内容不能超过 2000 个字符', trigger: 'blur' },
    { validator: validateContent, trigger: 'blur' },
  ],
  followedAt: [{ required: true, message: '请选择跟进时间', trigger: 'change' }],
}

onMounted(() => {
  if (canReadCustomer.value) {
    void loadCustomerCatalog()
  }
  if (canReadOpportunity.value) {
    void loadOpportunityCatalog()
  }
  void loadFollowUps()
})

async function loadCustomerCatalog(): Promise<void> {
  if (!canReadCustomer.value) {
    return
  }
  try {
    const result = await customerApi.list({ page: 1, size: 100, sort: 'code,asc' })
    const catalog: Record<number, { code: string; name: string }> = {}
    for (const customer of result.content) {
      catalog[customer.id] = { code: customer.code, name: customer.name }
    }
    customerCatalog.value = catalog
  } catch (error) {
    notifyApiError(error)
  }
}

async function loadOpportunityCatalog(): Promise<void> {
  if (!canReadOpportunity.value) {
    return
  }
  try {
    const result = await listOpportunities({
      page: 1,
      size: 100,
    })
    allOpportunities.value = result.content
    opportunityOptions.value = result.content
    const catalog: Record<number, { code: string; name: string }> = {}
    for (const opportunity of result.content) {
      catalog[opportunity.id] = {
        code: opportunity.code,
        name: opportunity.name,
      }
    }
    opportunityCatalog.value = catalog
  } catch (error) {
    notifyApiError(error)
  }
}

async function loadFilterOpportunityOptions(): Promise<void> {
  if (!canReadOpportunity.value) {
    return
  }
  if (customerId.value === null) {
    opportunityOptions.value = allOpportunities.value
    return
  }
  try {
    const result = await listOpportunities({
      page: 1,
      size: 100,
      customerId: customerId.value,
    })
    opportunityOptions.value = result.content
    const catalog = { ...opportunityCatalog.value }
    for (const opportunity of result.content) {
      catalog[opportunity.id] = {
        code: opportunity.code,
        name: opportunity.name,
      }
    }
    opportunityCatalog.value = catalog
  } catch (error) {
    opportunityOptions.value = []
    notifyApiError(error)
  }
}

async function loadFollowUps(): Promise<void> {
  loading.value = true
  loadError.value = null
  try {
    const result = await listFollowUps({
      page: page.value,
      size: size.value,
      customerId: customerId.value,
      opportunityId: opportunityId.value,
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
  void loadFollowUps()
}

function resetFilters(): void {
  customerId.value = null
  opportunityId.value = null
  opportunityOptions.value = allOpportunities.value
  page.value = 1
  void loadFollowUps()
}

function handleFilterCustomerChange(id: number | null): void {
  customerId.value = id
  opportunityId.value = null
  void loadFilterOpportunityOptions()
  search()
}

function handleFilterOpportunityChange(): void {
  search()
}

function handleCurrentChange(): void {
  void loadFollowUps()
}

function handleSizeChange(): void {
  page.value = 1
  void loadFollowUps()
}

function customerLabel(value: unknown): string {
  const row = value as FollowUpRecord
  const code = row.customerCode ?? customerCatalog.value[row.customerId]?.code
  const name = row.customerName ?? customerCatalog.value[row.customerId]?.name
  if (code && name) {
    return `${code} · ${name}`
  }
  return name ?? code ?? `客户 #${row.customerId}`
}

function opportunityLabel(value: unknown): string {
  const row = value as FollowUpRecord
  if (row.opportunityId === null || row.opportunityId === undefined) {
    return '-'
  }
  const code =
    row.opportunityCode ?? opportunityCatalog.value[row.opportunityId]?.code
  const name =
    row.opportunityName ?? opportunityCatalog.value[row.opportunityId]?.name
  if (code && name) {
    return `${code} · ${name}`
  }
  return name ?? code ?? `商机 #${row.opportunityId}`
}

function openCreate(): void {
  form.customerId = customerId.value
  form.opportunityId = opportunityId.value
  form.content = ''
  form.followedAt = new Date()
  formError.value = null
  dialogOpportunityOptions.value = opportunityOptions.value.filter(
    (item) => form.customerId !== null && item.customerId === form.customerId,
  )
  if (form.customerId !== null) {
    void loadDialogOpportunityOptions(form.customerId, form.opportunityId)
  }
  saveKey.value = createIdempotencyKey()
  dialogVisible.value = true
  void nextTick(() => formRef.value?.clearValidate())
}

async function loadDialogOpportunityOptions(
  selectedCustomerId: number,
  keepOpportunityId: number | null = null,
): Promise<void> {
  if (!canReadOpportunity.value) {
    return
  }
  try {
    const result = await listOpportunities({
      page: 1,
      size: 100,
      customerId: selectedCustomerId,
    })
    dialogOpportunityOptions.value = result.content
    if (
      keepOpportunityId !== null &&
      !result.content.some((item) => item.id === keepOpportunityId)
    ) {
      form.opportunityId = null
    }
  } catch (error) {
    dialogOpportunityOptions.value = []
    notifyApiError(error)
  }
}

function handleDialogCustomerChange(id: number | null): void {
  form.customerId = id
  form.opportunityId = null
  dialogOpportunityOptions.value = []
  if (id !== null) {
    void loadDialogOpportunityOptions(id)
  }
}

async function submit(): Promise<void> {
  if (saving.value) {
    return
  }
  const formInstance = formRef.value
  if (!formInstance || form.customerId === null || !form.followedAt) {
    return
  }
  const valid = await formInstance.validate().catch(() => false)
  if (!valid) {
    return
  }
  saving.value = true
  formError.value = null
  try {
    const created = await createFollowUp(
      {
        customerId: form.customerId,
        opportunityId: form.opportunityId,
        content: form.content.trim(),
        followedAt: form.followedAt.toISOString(),
      },
      saveKey.value,
    )
    ElMessage.success('跟进记录已追加')
    saveKey.value = ''
    dialogVisible.value = false
    customerId.value = created.customerId
    opportunityId.value = created.opportunityId ?? null
    await loadFilterOpportunityOptions()
    await loadFollowUps()
  } catch (error) {
    formError.value = toApiError(error)
    notifyApiError(error)
    if (shouldRotateIdempotencyKey(formError.value)) {
      saveKey.value = createIdempotencyKey()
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
  dialogOpportunityOptions.value = []
}
</script>

<template>
  <section class="page">
    <div class="page-heading">
      <div>
        <h1>客户跟进</h1>
        <p>
          跟进记录只追加和查询，不提供修改或删除。可按客户或商机筛选，
          新增时商机必须属于所选客户。
        </p>
      </div>
      <ElButton v-if="canWrite && canReadCustomer" type="primary" @click="openCreate">
        新增跟进
      </ElButton>
    </div>

    <ElCard class="data-card">
      <div class="toolbar">
        <div class="toolbar-fields">
          <RemoteEntitySelect
            v-if="canReadCustomer"
            v-model="customerId"
            entity="customer"
            placeholder="全部客户"
            class="filter-select-wide"
            @change="handleFilterCustomerChange"
          />
          <ElSelect
            v-if="canReadOpportunity"
            v-model="opportunityId"
            class="filter-select-wide"
            clearable
            placeholder="全部商机"
            @change="handleFilterOpportunityChange"
          >
            <ElOption
              v-for="opportunity in opportunityOptions"
              :key="opportunity.id"
              :label="`${opportunity.code} · ${opportunity.name}`"
              :value="opportunity.id"
            />
          </ElSelect>
        </div>
        <div class="toolbar-actions">
          <ElButton type="primary" plain :loading="loading" @click="search">查询</ElButton>
          <ElButton :disabled="loading" @click="resetFilters">重置</ElButton>
        </div>
      </div>

      <ApiErrorAlert v-if="loadError" :error="loadError" title="跟进记录加载失败">
        <template #actions>
          <ElButton size="small" @click="loadFollowUps">重试</ElButton>
        </template>
      </ApiErrorAlert>

      <ElTable
        v-loading="loading"
        :data="rows"
        row-key="id"
        :empty-text="loadError ? '跟进记录加载失败' : hasLoaded ? '暂无跟进记录' : '正在加载跟进记录'"
        class="data-table"
      >
        <ElTableColumn label="跟进时间" width="175">
          <template #default="{ row }">{{ formatDateTime(row.followedAt) }}</template>
        </ElTableColumn>
        <ElTableColumn label="客户" min-width="180" show-overflow-tooltip>
          <template #default="{ row }">{{ customerLabel(row) }}</template>
        </ElTableColumn>
        <ElTableColumn label="商机" min-width="180" show-overflow-tooltip>
          <template #default="{ row }">{{ opportunityLabel(row) }}</template>
        </ElTableColumn>
        <ElTableColumn prop="content" label="跟进内容" min-width="260" show-overflow-tooltip />
        <ElTableColumn prop="createdBy" label="创建人 ID" width="105">
          <template #default="{ row }">{{ row.createdBy ?? '-' }}</template>
        </ElTableColumn>
        <ElTableColumn label="创建时间" width="175">
          <template #default="{ row }">{{ formatDateTime(row.createdAt) }}</template>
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
      title="新增跟进记录"
      width="min(620px, 94vw)"
      :close-on-click-modal="false"
      :close-on-press-escape="!saving"
      @closed="handleDialogClosed"
    >
      <ApiErrorAlert v-if="formError" :error="formError" title="跟进记录保存失败" />

      <ElForm
        ref="formRef"
        :model="form"
        :rules="rules"
        label-position="top"
        @submit.prevent
      >
        <ElFormItem label="客户" prop="customerId">
          <RemoteEntitySelect
            v-if="canReadCustomer"
            v-model="form.customerId"
            entity="customer"
            :disabled="saving"
            placeholder="选择客户"
            @change="handleDialogCustomerChange"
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
        <ElFormItem v-if="canReadOpportunity" label="商机（可选）">
          <ElSelect
            v-model="form.opportunityId"
            clearable
            :disabled="saving || form.customerId === null"
            placeholder="选择该客户的商机"
            class="full-width"
          >
            <ElOption
              v-for="opportunity in dialogOpportunityOptions"
              :key="opportunity.id"
              :label="`${opportunity.code} · ${opportunity.name}`"
              :value="opportunity.id"
            />
          </ElSelect>
        </ElFormItem>
        <ElFormItem label="跟进时间" prop="followedAt">
          <ElDatePicker
            v-model="form.followedAt"
            type="datetime"
            :disabled="saving"
            placeholder="选择日期和时间"
            class="full-width"
          />
        </ElFormItem>
        <ElFormItem label="跟进内容" prop="content">
          <ElInput
            v-model="form.content"
            type="textarea"
            :rows="5"
            maxlength="2000"
            show-word-limit
            :disabled="saving"
          />
        </ElFormItem>
      </ElForm>

      <template #footer>
        <ElButton :disabled="saving" @click="dialogVisible = false">取消</ElButton>
        <ElButton type="primary" :loading="saving" @click="submit">保存跟进</ElButton>
      </template>
    </ElDialog>
  </section>
</template>
