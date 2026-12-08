<script setup lang="ts">
import { computed, nextTick, onMounted, reactive, ref } from 'vue'
import {
  ElButton,
  ElCard,
  ElCol,
  ElDialog,
  ElForm,
  ElFormItem,
  ElInput,
  ElMessage,
  ElOption,
  ElPagination,
  ElRow,
  ElSelect,
  ElTable,
  ElTableColumn,
  ElTag,
} from 'element-plus'
import type { FormInstance, FormItemRule, FormRules } from 'element-plus'
import { toApiError, type ApiError } from '../../api/errors'
import type { MasterRecord } from '../../api/types'
import { useAuthStore } from '../../stores/auth'
import {
  createIdempotencyKey,
  shouldRotateIdempotencyKey,
} from '../../utils/idempotency'
import { formatDateTime, textValue } from '../../utils/format'
import { notifyApiError } from '../../utils/notify'
import ApiErrorAlert from '../ApiErrorAlert.vue'
import type { FormFieldConfig, MasterDataConfig, TableColumnConfig } from './types'

const props = defineProps<{
  config: MasterDataConfig
}>()

type TagType = 'primary' | 'success' | 'info' | 'warning' | 'danger'

const config = props.config
const auth = useAuthStore()
const canWrite = computed(() => auth.hasAuthority(config.writePermission))

const rows = ref<MasterRecord[]>([])
const total = ref(0)
const page = ref(1)
const size = ref(10)
const keyword = ref('')
const status = ref('')
const sort = ref(config.sortOptions[0]?.value ?? 'createdAt,desc')
const loading = ref(false)
const loadError = ref<ApiError | null>(null)
const hasLoaded = ref(false)

const dialogVisible = ref(false)
const dialogMode = ref<'create' | 'edit'>('create')
const form = reactive<Record<string, string>>({})
const formRef = ref<FormInstance | null>(null)
const formError = ref<ApiError | null>(null)
const saving = ref(false)
const detailLoadingId = ref<number | null>(null)
const editingId = ref<number | null>(null)
const editingVersion = ref<number | null>(null)
const idempotencyKey = ref('')

const statusFilterOptions = computed(() => [
  { label: '全部状态', value: '' },
  ...config.statusOptions,
])

const emptyText = computed(() => {
  if (loadError.value) {
    return `${config.noun}加载失败`
  }
  return hasLoaded.value ? `暂无${config.noun}数据` : `正在加载${config.noun}`
})

const rules = computed<FormRules>(() => {
  const result: FormRules = {}
  for (const field of config.fields) {
    const fieldRules: FormItemRule[] = []
    if (field.required) {
      fieldRules.push({
        required: true,
        message: field.type === 'select' ? `请选择${field.label}` : `请输入${field.label}`,
        trigger: field.type === 'select' ? 'change' : 'blur',
      })
    }
    if (field.type === 'email') {
      fieldRules.push({
        validator: (_rule, value, callback) => {
          const text = typeof value === 'string' ? value.trim() : ''
          if (!text || /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(text)) {
            callback()
            return
          }
          callback(new Error('请输入正确的邮箱地址'))
        },
        trigger: 'blur',
      })
    }
    if (field.maxlength) {
      fieldRules.push({
        max: field.maxlength,
        message: `${field.label}不能超过 ${field.maxlength} 个字符`,
        trigger: 'blur',
      })
    }
    result[field.prop] = fieldRules
  }
  return result
})

const dialogTitle = computed(
  () => `${dialogMode.value === 'create' ? '新建' : '编辑'}${config.noun}`,
)

onMounted(() => {
  void load()
})

async function load(): Promise<void> {
  loading.value = true
  loadError.value = null
  try {
    const result = await config.api.list({
      page: page.value,
      size: size.value,
      keyword: keyword.value,
      status: status.value || undefined,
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
  void load()
}

function resetFilters(): void {
  keyword.value = ''
  status.value = ''
  sort.value = config.sortOptions[0]?.value ?? 'createdAt,desc'
  page.value = 1
  void load()
}

function handleCurrentChange(): void {
  void load()
}

function handleSizeChange(): void {
  page.value = 1
  void load()
}

function openCreate(): void {
  dialogMode.value = 'create'
  editingId.value = null
  editingVersion.value = null
  formError.value = null
  resetForm()
  idempotencyKey.value = createIdempotencyKey()
  dialogVisible.value = true
  void nextTick(() => formRef.value?.clearValidate())
}

async function openEdit(row: unknown): Promise<void> {
  const record = row as MasterRecord
  detailLoadingId.value = record.id
  try {
    const detail = await config.api.get(record.id)
    dialogMode.value = 'edit'
    editingId.value = detail.id
    editingVersion.value = detail.version
    formError.value = null
    applyDetail(detail)
    idempotencyKey.value = createIdempotencyKey()
    dialogVisible.value = true
    void nextTick(() => formRef.value?.clearValidate())
  } catch (error) {
    notifyApiError(error)
  } finally {
    detailLoadingId.value = null
  }
}

function resetForm(): void {
  for (const key of Object.keys(form)) {
    delete form[key]
  }
  for (const field of config.fields) {
    form[field.prop] = config.defaults[field.prop] ?? ''
  }
}

function applyDetail(detail: MasterRecord): void {
  for (const field of config.fields) {
    const value = detail[field.prop]
    form[field.prop] =
      value === null || value === undefined
        ? (config.defaults[field.prop] ?? '')
        : String(value)
  }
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
  saving.value = true
  formError.value = null
  try {
    const payload = buildPayload()
    if (dialogMode.value === 'create') {
      await config.api.create(payload, idempotencyKey.value)
      ElMessage.success(`${config.noun}创建成功`)
    } else if (editingId.value !== null) {
      await config.api.update(editingId.value, payload, idempotencyKey.value)
      ElMessage.success(`${config.noun}保存成功`)
    }
    idempotencyKey.value = ''
    dialogVisible.value = false
    await load()
  } catch (error) {
    formError.value = toApiError(error)
    notifyApiError(error)
    if (shouldRotateIdempotencyKey(formError.value)) {
      idempotencyKey.value = createIdempotencyKey()
    }
    if (formError.value.status === 409) {
      await load()
    }
  } finally {
    saving.value = false
  }
}

function buildPayload(): Record<string, unknown> {
  const payload: Record<string, unknown> = {}
  for (const field of config.fields) {
    const raw = form[field.prop] ?? ''
    const value = field.type === 'select' ? raw : raw.trim()
    payload[field.prop] = value === '' ? null : value
  }
  if (dialogMode.value === 'edit' && editingVersion.value !== null) {
    payload.version = editingVersion.value
  }
  return payload
}

function handleDialogClosed(): void {
  formRef.value?.clearValidate()
  formError.value = null
  idempotencyKey.value = ''
  saving.value = false
}

function labelFor(fieldProp: string, value: unknown): string {
  const field = config.fields.find((item) => item.prop === fieldProp)
  const option = field?.options?.find((item) => item.value === value)
  return option?.label ?? textValue(value)
}

function statusTagType(value: unknown): TagType {
  return value === 'ACTIVE' ? 'success' : 'info'
}

function itemTypeTagType(value: unknown): TagType {
  if (value === 'RAW_MATERIAL') {
    return 'warning'
  }
  if (value === 'COMPONENT') {
    return 'primary'
  }
  return 'success'
}

function cellText(column: TableColumnConfig, row: unknown): string {
  const record = row as MasterRecord
  if (column.kind === 'status') {
    return labelFor('status', record.status)
  }
  if (column.kind === 'itemType') {
    return labelFor('itemType', record.itemType)
  }
  if (column.kind === 'datetime') {
    return formatDateTime(record[column.prop])
  }
  return textValue(record[column.prop])
}

function placeholderFor(field: FormFieldConfig): string {
  if (field.placeholder) {
    return field.placeholder
  }
  return field.type === 'select' ? `请选择${field.label}` : `请输入${field.label}`
}
</script>

<template>
  <section class="page">
    <div class="page-heading">
      <div>
        <h1>{{ config.title }}</h1>
        <p>{{ config.description }}</p>
      </div>
      <ElButton v-if="canWrite" type="primary" @click="openCreate">
        新建{{ config.noun }}
      </ElButton>
    </div>

    <ElCard class="data-card">
      <div class="toolbar">
        <div class="toolbar-fields">
          <ElInput
            v-model="keyword"
            class="keyword-input"
            clearable
            :placeholder="config.searchPlaceholder"
            @keyup.enter="search"
          />
          <ElSelect
            v-model="status"
            class="filter-select"
            placeholder="全部状态"
            @change="search"
          >
            <ElOption
              v-for="option in statusFilterOptions"
              :key="option.value"
              :label="option.label"
              :value="option.value"
            />
          </ElSelect>
          <ElSelect v-model="sort" class="sort-select" @change="search">
            <ElOption
              v-for="option in config.sortOptions"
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

      <ApiErrorAlert
        v-if="loadError"
        :error="loadError"
        title="列表加载失败"
        class="list-error"
      >
        <template #actions>
          <ElButton size="small" @click="load">重试</ElButton>
        </template>
      </ApiErrorAlert>

      <ElTable
        v-loading="loading"
        :data="rows"
        row-key="id"
        :empty-text="emptyText"
        class="data-table"
      >
        <ElTableColumn
          v-for="column in config.columns"
          :key="column.prop"
          :prop="column.prop"
          :label="column.label"
          :width="column.width"
          :min-width="column.minWidth"
          show-overflow-tooltip
        >
          <template #default="{ row }">
            <ElTag
              v-if="column.kind === 'status'"
              :type="statusTagType(row.status)"
              effect="plain"
            >
              {{ cellText(column, row) }}
            </ElTag>
            <ElTag
              v-else-if="column.kind === 'itemType'"
              :type="itemTypeTagType(row.itemType)"
              effect="plain"
            >
              {{ cellText(column, row) }}
            </ElTag>
            <code v-else-if="column.kind === 'code'">{{ cellText(column, row) }}</code>
            <span v-else>{{ cellText(column, row) }}</span>
          </template>
        </ElTableColumn>
        <ElTableColumn v-if="canWrite" label="操作" width="90" fixed="right">
          <template #default="{ row }">
            <ElButton
              link
              type="primary"
              :loading="detailLoadingId === row.id"
              @click="openEdit(row)"
            >
              编辑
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
      <ApiErrorAlert
        v-if="formError"
        :error="formError"
        title="保存失败"
        class="dialog-error"
      />

      <ElForm
        ref="formRef"
        :model="form"
        :rules="rules"
        label-position="top"
        @submit.prevent
      >
        <ElRow :gutter="16">
          <ElCol
            v-for="field in config.fields"
            :key="field.prop"
            :xs="24"
            :sm="field.span ?? 12"
          >
            <ElFormItem :label="field.label" :prop="field.prop">
              <ElSelect
                v-if="field.type === 'select'"
                v-model="form[field.prop]"
                :placeholder="placeholderFor(field)"
                :disabled="saving"
                class="full-width"
              >
                <ElOption
                  v-for="option in field.options ?? []"
                  :key="option.value"
                  :label="option.label"
                  :value="option.value"
                />
              </ElSelect>
              <ElInput
                v-else-if="field.type === 'textarea'"
                v-model="form[field.prop]"
                type="textarea"
                :rows="field.rows ?? 3"
                :maxlength="field.maxlength"
                :placeholder="placeholderFor(field)"
                :disabled="saving"
                show-word-limit
              />
              <ElInput
                v-else
                v-model="form[field.prop]"
                :maxlength="field.maxlength"
                :placeholder="placeholderFor(field)"
                :disabled="saving"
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
  </section>
</template>
