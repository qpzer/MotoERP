<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref } from 'vue'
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
import { toApiError, type ApiError } from '../api/errors'
import {
  activateBom,
  createBom,
  getBom,
  listBoms,
  obsoleteBom,
  updateBom,
  type BomRecord,
  type BomSavePayload,
} from '../api/bom'
import { fetchItemOptions } from '../api/masterdata'
import type { MasterRecord } from '../api/types'
import ApiErrorAlert from '../components/ApiErrorAlert.vue'
import { useAuthStore } from '../stores/auth'
import {
  createIdempotencyKey,
  shouldRotateIdempotencyKey,
} from '../utils/idempotency'
import { formatDateTime } from '../utils/format'
import { notifyApiError } from '../utils/notify'

type DialogMode = 'create' | 'edit' | 'view'
type BomAction = 'activate' | 'obsolete'

interface EditableLine {
  uid: number
  componentItemId: number | null
  quantity: number
}

interface BomForm {
  productItemId: number | null
  bomVersion: number
  remark: string
  lines: EditableLine[]
}

const statusOptions = [
  { label: '草稿', value: 'DRAFT' },
  { label: '生效', value: 'ACTIVE' },
  { label: '作废', value: 'OBSOLETE' },
]

const itemTypeLabels: Record<string, string> = {
  RAW_MATERIAL: '原材料',
  COMPONENT: '组件',
  FINISHED_GOOD: '产成品',
}

const sortOptions = [
  { label: '创建时间（新→旧）', value: 'createdAt,desc' },
  { label: '创建时间（旧→新）', value: 'createdAt,asc' },
  { label: '更新时间（新→旧）', value: 'updatedAt,desc' },
]

const auth = useAuthStore()
const canWrite = computed(() => auth.hasAuthority('mes:bom:write'))

const rows = ref<BomRecord[]>([])
const total = ref(0)
const page = ref(1)
const size = ref(10)
const keyword = ref('')
const statusFilter = ref('')
const sort = ref(sortOptions[0].value)
const loading = ref(false)
const loadError = ref<ApiError | null>(null)
const hasLoaded = ref(false)

const itemCatalog = ref<MasterRecord[]>([])
const initialItemsLoaded = ref(false)
const itemSearchLoading = ref(false)
let itemSearchTimer: number | undefined
let nextLineUid = 1

const dialogVisible = ref(false)
const dialogMode = ref<DialogMode>('create')
const editing = ref<BomRecord | null>(null)
const formRef = ref<FormInstance | null>(null)
const form = reactive<BomForm>({
  productItemId: null,
  bomVersion: 1,
  remark: '',
  lines: [],
})
const formError = ref<ApiError | null>(null)
const lineError = ref('')
const saving = ref(false)
const detailLoadingId = ref<number | null>(null)
const bomSaveKey = ref('')
const actionLoading = ref<string | null>(null)
const actionKeys = new Map<string, string>()

const dialogTitle = computed(() => {
  const target = editing.value
  if (dialogMode.value === 'create') {
    return '新建 BOM'
  }
  const suffix = target ? ` · ${target.productCode} V${target.bomVersion}` : ''
  return `${dialogMode.value === 'edit' ? '编辑' : '查看'} BOM${suffix}`
})

const editable = computed(() => dialogMode.value !== 'view')

const emptyText = computed(() => {
  if (loadError.value) {
    return 'BOM 加载失败'
  }
  return hasLoaded.value ? '暂无 BOM 数据' : '正在加载 BOM'
})

const productOptions = computed(() =>
  itemCatalog.value.filter((item) => {
    const type = typeof item.itemType === 'string' ? item.itemType : ''
    return !type || type === 'FINISHED_GOOD' || type === 'COMPONENT'
  }),
)

const componentOptions = computed(() =>
  itemCatalog.value.filter((item) => {
    const type = typeof item.itemType === 'string' ? item.itemType : ''
    return !type || type === 'RAW_MATERIAL' || type === 'COMPONENT'
  }),
)

function validateVersion(
  _rule: unknown,
  value: unknown,
  callback: (error?: Error) => void,
): void {
  const number = Number(value)
  if (!Number.isInteger(number) || number <= 0) {
    callback(new Error('BOM 版本必须是大于 0 的整数'))
    return
  }
  callback()
}

const rules: FormRules = {
  productItemId: [{ required: true, message: '请选择产品', trigger: 'change' }],
  bomVersion: [
    { required: true, message: '请输入 BOM 版本', trigger: 'blur' },
    { validator: validateVersion, trigger: 'blur' },
  ],
}

onMounted(() => {
  void loadBoms()
})

onBeforeUnmount(() => {
  window.clearTimeout(itemSearchTimer)
})

async function loadBoms(): Promise<void> {
  loading.value = true
  loadError.value = null
  try {
    const result = await listBoms({
      page: page.value,
      size: size.value,
      keyword: keyword.value,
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
  void loadBoms()
}

function resetFilters(): void {
  keyword.value = ''
  statusFilter.value = ''
  sort.value = sortOptions[0].value
  page.value = 1
  void loadBoms()
}

function handleCurrentChange(): void {
  void loadBoms()
}

function handleSizeChange(): void {
  page.value = 1
  void loadBoms()
}

function scheduleItemSearch(query: string): void {
  window.clearTimeout(itemSearchTimer)
  itemSearchTimer = window.setTimeout(() => {
    void searchItems(query)
  }, 250)
}

async function searchItems(query: string): Promise<void> {
  itemSearchLoading.value = true
  try {
    const result = await fetchItemOptions(query)
    cacheItems(result.content)
    if (!query.trim()) {
      initialItemsLoaded.value = true
    }
  } catch (error) {
    notifyApiError(error)
  } finally {
    itemSearchLoading.value = false
  }
}

function cacheItems(items: MasterRecord[]): void {
  const map = new Map(itemCatalog.value.map((item) => [item.id, item]))
  for (const item of items) {
    map.set(item.id, item)
  }
  itemCatalog.value = [...map.values()]
}

function cacheBomItems(bom: BomRecord): void {
  cacheItem(bom.productItemId, bom.productCode, bom.productName, '')
  for (const line of bom.lines ?? []) {
    cacheItem(line.componentItemId, line.componentCode, line.componentName, line.unit)
  }
}

function cacheItem(
  id: number,
  code: string,
  name: string,
  unit: string,
  itemType = '',
): void {
  if (itemCatalog.value.some((item) => item.id === id)) {
    return
  }
  cacheItems([
    {
      id,
      code,
      name,
      unit,
      itemType,
      status: 'ACTIVE',
      version: 0,
    },
  ])
}

function itemLabel(item: MasterRecord): string {
  const type = typeof item.itemType === 'string' ? item.itemType : ''
  const typeLabel = type ? `（${itemTypeLabels[type] ?? type}）` : ''
  const unit = item.unit ? ` / ${item.unit}` : ''
  return `${item.code} · ${item.name}${typeLabel}${unit}`
}

function createLine(componentItemId: number | null = null, quantity = 1): EditableLine {
  return {
    uid: nextLineUid++,
    componentItemId,
    quantity,
  }
}

function resetForm(): void {
  form.productItemId = null
  form.bomVersion = 1
  form.remark = ''
  form.lines = [createLine()]
  lineError.value = ''
}

function ensureItemOptions(): void {
  if (!initialItemsLoaded.value) {
    void searchItems('')
  }
}

function openCreate(): void {
  if (detailLoadingId.value !== null) {
    return
  }
  dialogMode.value = 'create'
  editing.value = null
  formError.value = null
  resetForm()
  bomSaveKey.value = createIdempotencyKey()
  dialogVisible.value = true
  ensureItemOptions()
  void nextTick(() => formRef.value?.clearValidate())
}

async function openEdit(row: unknown): Promise<void> {
  const bom = row as BomRecord
  if (bom.status !== 'DRAFT') {
    ElMessage.warning('只有草稿 BOM 可以编辑')
    return
  }
  await openDetail(bom, 'edit')
}

async function openView(row: unknown): Promise<void> {
  await openDetail(row, 'view')
}

async function openCopy(row: unknown): Promise<void> {
  const bom = row as BomRecord
  if (detailLoadingId.value !== null) {
    return
  }
  detailLoadingId.value = bom.id
  try {
    const detail = await getBom(bom.id)
    cacheBomItems(detail)
    dialogMode.value = 'create'
    editing.value = null
    formError.value = null
    form.productItemId = detail.productItemId
    form.bomVersion = detail.bomVersion + 1
    form.remark = detail.remark ?? ''
    form.lines = (detail.lines ?? []).map((line) =>
      createLine(line.componentItemId, line.quantity),
    )
    if (form.lines.length === 0) {
      form.lines = [createLine()]
    }
    lineError.value = ''
    bomSaveKey.value = createIdempotencyKey()
    dialogVisible.value = true
    ensureItemOptions()
  } catch (error) {
    notifyApiError(error)
  } finally {
    detailLoadingId.value = null
  }
}

async function openDetail(row: unknown, mode: 'edit' | 'view'): Promise<void> {
  const bom = row as BomRecord
  if (detailLoadingId.value !== null) {
    return
  }
  detailLoadingId.value = bom.id
  try {
    const detail = await getBom(bom.id)
    if (mode === 'edit' && detail.status !== 'DRAFT') {
      ElMessage.warning('该 BOM 已不是草稿状态，不能编辑')
      return
    }
    cacheBomItems(detail)
    dialogMode.value = mode
    editing.value = detail
    formError.value = null
    form.productItemId = detail.productItemId
    form.bomVersion = detail.bomVersion
    form.remark = detail.remark ?? ''
    form.lines = (detail.lines ?? []).map((line) =>
      createLine(line.componentItemId, line.quantity),
    )
    if (form.lines.length === 0) {
      form.lines = [createLine()]
    }
    lineError.value = ''
    bomSaveKey.value = mode === 'edit' ? createIdempotencyKey() : ''
    dialogVisible.value = true
    ensureItemOptions()
    void nextTick(() => formRef.value?.clearValidate())
  } catch (error) {
    notifyApiError(error)
  } finally {
    detailLoadingId.value = null
  }
}

function addLine(): void {
  form.lines.push(createLine())
  lineError.value = ''
}

function removeLine(uid: number): void {
  form.lines = form.lines.filter((line) => line.uid !== uid)
  lineError.value = ''
}

function validateLines(): string {
  if (form.productItemId === null) {
    return '请选择产品。'
  }
  if (form.lines.length === 0) {
    return '至少需要一条物料明细。'
  }
  const components = new Set<number>()
  for (let index = 0; index < form.lines.length; index += 1) {
    const line = form.lines[index]
    if (line.componentItemId === null) {
      return `第 ${index + 1} 行请选择组件。`
    }
    if (line.componentItemId === form.productItemId) {
      return '产品不能与自身组件相同。'
    }
    if (components.has(line.componentItemId)) {
      return '同一 BOM 中组件不能重复。'
    }
    if (!Number.isFinite(line.quantity) || line.quantity <= 0) {
      return `第 ${index + 1} 行的数量必须大于 0。`
    }
    components.add(line.componentItemId)
  }
  return ''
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
  const message = validateLines()
  if (message) {
    lineError.value = message
    return
  }
  if (form.productItemId === null) {
    return
  }

  const payload: BomSavePayload = {
    productItemId: form.productItemId,
    bomVersion: form.bomVersion,
    remark: form.remark.trim() || null,
    lines: form.lines.map((line) => ({
      componentItemId: line.componentItemId as number,
      quantity: line.quantity,
    })),
  }
  if (dialogMode.value === 'edit' && editing.value) {
    payload.version = editing.value.version
  }

  saving.value = true
  formError.value = null
  try {
    if (dialogMode.value === 'create') {
      await createBom(payload, bomSaveKey.value)
      ElMessage.success('BOM 创建成功')
    } else if (dialogMode.value === 'edit' && editing.value) {
      await updateBom(editing.value.id, payload, bomSaveKey.value)
      ElMessage.success('BOM 保存成功')
    }
    bomSaveKey.value = ''
    dialogVisible.value = false
    await loadBoms()
  } catch (error) {
    formError.value = toApiError(error)
    notifyApiError(error)
    if (shouldRotateIdempotencyKey(formError.value)) {
      bomSaveKey.value = createIdempotencyKey()
    }
    if (formError.value.status === 409) {
      await loadBoms()
    }
  } finally {
    saving.value = false
  }
}

async function changeStatus(row: unknown, action: BomAction): Promise<void> {
  const bom = row as BomRecord
  const actionName = action === 'activate' ? '生效' : '作废'
  try {
    await ElMessageBox.confirm(
      `确认将 ${bom.productCode} V${bom.bomVersion} ${actionName}？此操作会改变 BOM 状态。`,
      `${actionName} BOM`,
      {
        confirmButtonText: `确认${actionName}`,
        cancelButtonText: '取消',
        type: 'warning',
      },
    )
  } catch {
    return
  }

  const mapKey = `${action}:${bom.id}`
  const operation = `${action}:${bom.id}`
  let key = actionKeys.get(mapKey)
  if (!key) {
    key = createIdempotencyKey()
    actionKeys.set(mapKey, key)
  }

  actionLoading.value = operation
  try {
    if (action === 'activate') {
      await activateBom(bom.id, key)
    } else {
      await obsoleteBom(bom.id, key)
    }
    actionKeys.delete(mapKey)
    ElMessage.success(`BOM 已${actionName}`)
    await loadBoms()
  } catch (error) {
    const apiError = notifyApiError(error)
    if (shouldRotateIdempotencyKey(apiError)) {
      actionKeys.delete(mapKey)
    }
    if (apiError.status === 409) {
      await loadBoms()
    }
  } finally {
    actionLoading.value = null
  }
}

function handleDialogClosed(): void {
  formRef.value?.clearValidate()
  formError.value = null
  lineError.value = ''
  bomSaveKey.value = ''
  saving.value = false
}

function statusLabel(value: string): string {
  return statusOptions.find((option) => option.value === value)?.label ?? value
}

function statusTagType(value: string): 'info' | 'success' | 'danger' {
  if (value === 'ACTIVE') {
    return 'success'
  }
  if (value === 'OBSOLETE') {
    return 'danger'
  }
  return 'info'
}

function lineCount(row: unknown): string {
  const bom = row as BomRecord
  return bom.lines ? String(bom.lines.length) : '—'
}
</script>

<template>
  <section class="page">
    <div class="page-heading">
      <div>
        <h1>BOM 管理</h1>
        <p>
          单层 BOM 由产品、版本和物料行组成。草稿可编辑；生效和作废属于状态操作，
          生效 BOM 不直接修改，变更时请从现有版本复制并新建下一版本。
        </p>
      </div>
      <ElButton v-if="canWrite" type="primary" @click="openCreate">新建 BOM</ElButton>
    </div>

    <ElCard class="data-card">
      <div class="toolbar">
        <div class="toolbar-fields">
          <ElInput
            v-model="keyword"
            class="keyword-input"
            clearable
            placeholder="搜索产品编码、名称或版本"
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

      <ApiErrorAlert v-if="loadError" :error="loadError" title="BOM 列表加载失败">
        <template #actions>
          <ElButton size="small" @click="loadBoms">重试</ElButton>
        </template>
      </ApiErrorAlert>

      <ElTable
        v-loading="loading"
        :data="rows"
        row-key="id"
        :empty-text="emptyText"
        class="data-table"
      >
        <ElTableColumn label="产品" min-width="230">
          <template #default="{ row }">
            <div class="stacked-cell">
              <code>{{ row.productCode }}</code>
              <span>{{ row.productName }}</span>
            </div>
          </template>
        </ElTableColumn>
        <ElTableColumn label="版本" width="90">
          <template #default="{ row }">V{{ row.bomVersion }}</template>
        </ElTableColumn>
        <ElTableColumn label="状态" width="90">
          <template #default="{ row }">
            <ElTag :type="statusTagType(row.status)" effect="plain">
              {{ statusLabel(row.status) }}
            </ElTag>
          </template>
        </ElTableColumn>
        <ElTableColumn label="物料行" width="90">
          <template #default="{ row }">{{ lineCount(row) }}</template>
        </ElTableColumn>
        <ElTableColumn prop="remark" label="备注" min-width="170" show-overflow-tooltip />
        <ElTableColumn label="更新时间" width="175">
          <template #default="{ row }">{{ formatDateTime(row.updatedAt) }}</template>
        </ElTableColumn>
        <ElTableColumn label="操作" width="320" fixed="right">
          <template #default="{ row }">
            <ElButton
              link
              type="primary"
              :loading="detailLoadingId === row.id"
              @click="openView(row)"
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
              :loading="actionLoading === `activate:${row.id}`"
              @click="changeStatus(row, 'activate')"
            >
              生效
            </ElButton>
            <ElButton
              v-if="row.status === 'ACTIVE' && canWrite"
              link
              type="danger"
              :loading="actionLoading === `obsolete:${row.id}`"
              @click="changeStatus(row, 'obsolete')"
            >
              作废
            </ElButton>
            <ElButton
              v-if="row.status !== 'DRAFT' && canWrite"
              link
              type="primary"
              :loading="detailLoadingId === row.id"
              @click="openCopy(row)"
            >
              复制新版本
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
      <ApiErrorAlert v-if="formError" :error="formError" title="保存失败" />

      <ElForm
        ref="formRef"
        :model="form"
        :rules="rules"
        label-position="top"
        :disabled="!editable"
        @submit.prevent
      >
        <ElRow :gutter="16">
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="产品" prop="productItemId">
              <ElSelect
                v-model="form.productItemId"
                filterable
                remote
                :remote-method="scheduleItemSearch"
                :loading="itemSearchLoading"
                :disabled="!editable"
                placeholder="搜索产成品或组件"
                class="full-width"
              >
                <ElOption
                  v-for="item in productOptions"
                  :key="item.id"
                  :label="itemLabel(item)"
                  :value="item.id"
                />
              </ElSelect>
            </ElFormItem>
          </ElCol>
          <ElCol :xs="12" :sm="6">
            <ElFormItem label="BOM 版本" prop="bomVersion">
              <ElInputNumber
                v-model="form.bomVersion"
                :min="1"
                :step="1"
                :precision="0"
                :disabled="!editable"
                controls-position="right"
                class="full-width"
              />
            </ElFormItem>
          </ElCol>
          <ElCol :xs="12" :sm="6">
            <ElFormItem label="状态">
              <ElTag :type="statusTagType(editing?.status ?? 'DRAFT')" effect="plain">
                {{ statusLabel(editing?.status ?? 'DRAFT') }}
              </ElTag>
            </ElFormItem>
          </ElCol>
          <ElCol :span="24">
            <ElFormItem label="备注">
              <ElInput
                v-model="form.remark"
                type="textarea"
                :rows="2"
                maxlength="500"
                show-word-limit
                :disabled="!editable"
                placeholder="可选"
              />
            </ElFormItem>
          </ElCol>
        </ElRow>
      </ElForm>

      <div class="bom-lines">
        <div class="bom-lines-heading">
          <div>
            <strong>物料明细（单层）</strong>
            <span class="muted-text">组件不能重复，数量必须大于 0。</span>
          </div>
          <ElButton v-if="editable" size="small" @click="addLine">添加行</ElButton>
        </div>

        <ElTable :data="form.lines" size="small" row-key="uid" empty-text="暂无物料行">
          <ElTableColumn label="行号" width="64">
            <template #default="{ $index }">{{ $index + 1 }}</template>
          </ElTableColumn>
          <ElTableColumn label="组件" min-width="300">
            <template #default="{ row }">
              <ElSelect
                v-model="row.componentItemId"
                filterable
                remote
                :remote-method="scheduleItemSearch"
                :loading="itemSearchLoading"
                :disabled="!editable"
                placeholder="搜索原材料或组件"
                class="full-width"
                @change="lineError = ''"
              >
                <ElOption
                  v-for="item in componentOptions"
                  :key="item.id"
                  :label="itemLabel(item)"
                  :value="item.id"
                />
              </ElSelect>
            </template>
          </ElTableColumn>
          <ElTableColumn label="数量" width="160">
            <template #default="{ row }">
              <ElInputNumber
                v-model="row.quantity"
                :min="0.001"
                :step="1"
                :precision="3"
                :disabled="!editable"
                controls-position="right"
                class="full-width"
                @change="lineError = ''"
              />
            </template>
          </ElTableColumn>
          <ElTableColumn v-if="editable" label="操作" width="80">
            <template #default="{ row }">
              <ElButton link type="danger" @click="removeLine(row.uid)">删除</ElButton>
            </template>
          </ElTableColumn>
        </ElTable>

        <ElAlert
          v-if="lineError"
          :title="lineError"
          type="error"
          :closable="false"
          show-icon
          class="line-error"
        />
      </div>

      <template #footer>
        <ElButton :disabled="saving" @click="dialogVisible = false">
          {{ editable ? '取消' : '关闭' }}
        </ElButton>
        <ElButton
          v-if="editable"
          type="primary"
          :loading="saving"
          @click="submit"
        >
          保存
        </ElButton>
      </template>
    </ElDialog>
  </section>
</template>
