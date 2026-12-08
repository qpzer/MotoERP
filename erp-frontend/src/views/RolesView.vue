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
  ElRow,
  ElSelect,
  ElTable,
  ElTableColumn,
  ElTag,
  ElTree,
} from 'element-plus'
import type { FormInstance, FormRules } from 'element-plus'
import { toApiError, type ApiError } from '../api/errors'
import {
  assignRolePermissions,
  createRole,
  fetchPermissionTree,
  listRoles,
  updateRole,
  type PermissionNode,
  type RoleRow,
} from '../api/system'
import ApiErrorAlert from '../components/ApiErrorAlert.vue'
import { useAuthStore } from '../stores/auth'
import {
  createIdempotencyKey,
  shouldRotateIdempotencyKey,
} from '../utils/idempotency'
import { formatDateTime } from '../utils/format'
import { notifyApiError } from '../utils/notify'

const statusOptions = [
  { label: '启用', value: 'ACTIVE' },
  { label: '停用', value: 'DISABLED' },
]

const auth = useAuthStore()
const canWrite = computed(() => auth.hasAuthority('system:role:write'))

const roles = ref<RoleRow[]>([])
const loading = ref(false)
const loadError = ref<ApiError | null>(null)
const hasLoaded = ref(false)
const keyword = ref('')
const statusFilter = ref('')

const permissionTree = ref<PermissionNode[]>([])
const permissionError = ref<ApiError | null>(null)
const permissionLoading = ref(false)

const dialogVisible = ref(false)
const dialogMode = ref<'create' | 'edit'>('create')
const editing = ref<RoleRow | null>(null)
const formRef = ref<FormInstance | null>(null)
const form = reactive({
  code: '',
  name: '',
  status: 'ACTIVE',
})
const formError = ref<ApiError | null>(null)
const saving = ref(false)
const saveKey = ref('')
const createTreeRef = ref<any>(null)

const permissionDialogVisible = ref(false)
const permissionTarget = ref<RoleRow | null>(null)
const permissionErrorInDialog = ref<ApiError | null>(null)
const permissionSaving = ref(false)
const permissionSaveKey = ref('')
const permissionTreeRef = ref<any>(null)

const dialogTitle = computed(() =>
  dialogMode.value === 'create' ? '新建角色' : '编辑角色',
)

const emptyText = computed(() => {
  if (loadError.value) {
    return '角色加载失败'
  }
  return hasLoaded.value ? '暂无角色数据' : '正在加载角色'
})

const filteredRoles = computed(() =>
  roles.value.filter((role) => {
    const text = keyword.value.trim().toLowerCase()
    const matchesKeyword =
      !text ||
      role.code.toLowerCase().includes(text) ||
      role.name.toLowerCase().includes(text)
    const matchesStatus = !statusFilter.value || role.status === statusFilter.value
    return matchesKeyword && matchesStatus
  }),
)

const rules: FormRules = {
  code: [
    { required: true, message: '请输入角色编码', trigger: 'blur' },
    { max: 64, message: '角色编码不能超过 64 个字符', trigger: 'blur' },
    {
      pattern: /^[A-Za-z][A-Za-z0-9_]{1,63}$/,
      message: '角色编码须以字母开头，只能包含字母、数字和下划线',
      trigger: 'blur',
    },
  ],
  name: [
    { required: true, message: '请输入角色名称', trigger: 'blur' },
    { max: 100, message: '角色名称不能超过 100 个字符', trigger: 'blur' },
  ],
  status: [{ required: true, message: '请选择状态', trigger: 'change' }],
}

const parentById = computed(() => {
  const map = new Map<number, number | null>()
  const walk = (nodes: PermissionNode[]): void => {
    for (const node of nodes) {
      map.set(node.id, node.parentId ?? null)
      walk(node.children ?? [])
    }
  }
  walk(permissionTree.value)
  return map
})

onMounted(() => {
  void loadRoles()
  void loadPermissionTree()
})

async function loadRoles(): Promise<void> {
  loading.value = true
  loadError.value = null
  try {
    roles.value = await listRoles()
    hasLoaded.value = true
  } catch (error) {
    loadError.value = toApiError(error)
    notifyApiError(error)
  } finally {
    loading.value = false
  }
}

async function loadPermissionTree(): Promise<void> {
  permissionLoading.value = true
  permissionError.value = null
  try {
    permissionTree.value = await fetchPermissionTree()
  } catch (error) {
    permissionError.value = toApiError(error)
    notifyApiError(error)
  } finally {
    permissionLoading.value = false
  }
}

function openCreate(): void {
  dialogMode.value = 'create'
  editing.value = null
  form.code = ''
  form.name = ''
  form.status = 'ACTIVE'
  formError.value = null
  saveKey.value = createIdempotencyKey()
  dialogVisible.value = true
  void nextTick(() => createTreeRef.value?.setCheckedKeys([]))
}

function openEdit(row: unknown): void {
  const role = row as RoleRow
  dialogMode.value = 'edit'
  editing.value = role
  form.code = role.code
  form.name = role.name
  form.status = role.status
  formError.value = null
  saveKey.value = createIdempotencyKey()
  dialogVisible.value = true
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
    if (dialogMode.value === 'create') {
      await createRole(
        {
          code: form.code.trim().toUpperCase(),
          name: form.name.trim(),
          status: form.status,
          permissionIds: collectCheckedPermissionIds(createTreeRef.value),
        },
        saveKey.value,
      )
      ElMessage.success('角色创建成功')
    } else if (editing.value) {
      await updateRole(
        editing.value.id,
        {
          code: editing.value.code,
          name: form.name.trim(),
          status: form.status,
          version: editing.value.version,
          permissionIds: [...(editing.value.permissionIds ?? [])],
        },
        saveKey.value,
      )
      ElMessage.success('角色保存成功')
    }
    saveKey.value = ''
    dialogVisible.value = false
    await loadRoles()
  } catch (error) {
    formError.value = toApiError(error)
    notifyApiError(error)
    if (shouldRotateIdempotencyKey(formError.value)) {
      saveKey.value = createIdempotencyKey()
    }
    if (formError.value.status === 409) {
      await loadRoles()
    }
  } finally {
    saving.value = false
  }
}

function openPermissionDialog(row: unknown): void {
  if (permissionLoading.value) {
    ElMessage.warning('权限树正在加载，请稍后再试')
    return
  }
  if (permissionError.value) {
    ElMessage.warning('权限树加载失败，请先重试加载')
    return
  }
  const role = row as RoleRow
  permissionTarget.value = role
  permissionErrorInDialog.value = null
  permissionSaveKey.value = createIdempotencyKey()
  permissionDialogVisible.value = true
  void nextTick(() =>
    permissionTreeRef.value?.setCheckedKeys([...(role.permissionIds ?? [])]),
  )
}

async function savePermissions(): Promise<void> {
  if (permissionSaving.value || !permissionTarget.value) {
    return
  }
  permissionSaving.value = true
  permissionErrorInDialog.value = null
  try {
    await assignRolePermissions(
      permissionTarget.value.id,
      collectCheckedPermissionIds(permissionTreeRef.value),
      permissionSaveKey.value,
    )
    ElMessage.success('角色权限已更新')
    permissionSaveKey.value = ''
    permissionDialogVisible.value = false
    await loadRoles()
  } catch (error) {
    permissionErrorInDialog.value = toApiError(error)
    notifyApiError(error)
    if (shouldRotateIdempotencyKey(permissionErrorInDialog.value)) {
      permissionSaveKey.value = createIdempotencyKey()
    }
  } finally {
    permissionSaving.value = false
  }
}

function collectCheckedPermissionIds(tree: any): number[] {
  const checked = (tree?.getCheckedKeys(false) ?? []) as Array<number | string>
  const ids = checked
    .map((value) => Number(value))
    .filter((value) => Number.isFinite(value))
  const withAncestors = new Set<number>(ids)
  for (const id of ids) {
    let parent = parentById.value.get(id)
    while (parent !== null && parent !== undefined && !withAncestors.has(parent)) {
      withAncestors.add(parent)
      parent = parentById.value.get(parent)
    }
  }
  return [...withAncestors]
}

function handleDialogClosed(): void {
  formRef.value?.clearValidate()
  formError.value = null
  saveKey.value = ''
}

function handlePermissionDialogClosed(): void {
  permissionErrorInDialog.value = null
  permissionSaveKey.value = ''
}

function statusTagType(value: string): 'success' | 'info' {
  return value === 'ACTIVE' ? 'success' : 'info'
}

function permissionCount(row: unknown): number {
  const role = row as RoleRow
  return role.permissionIds?.length ?? 0
}
</script>

<template>
  <section class="page">
    <div class="page-heading">
      <div>
        <h1>角色权限</h1>
        <p>
          角色接口一次返回全部角色，本页在本地筛选。新建角色可设置初始权限；
          已有角色的权限通过「分配权限」单独提交，保存时会自动补全所选菜单的上级目录。
        </p>
      </div>
      <ElButton v-if="canWrite" type="primary" @click="openCreate">新建角色</ElButton>
    </div>

    <ElCard class="data-card">
      <div class="toolbar">
        <div class="toolbar-fields">
          <ElInput
            v-model="keyword"
            class="keyword-input"
            clearable
            placeholder="筛选角色编码或名称"
          />
          <ElSelect
            v-model="statusFilter"
            class="filter-select"
            placeholder="全部状态"
          >
            <ElOption label="全部状态" value="" />
            <ElOption
              v-for="option in statusOptions"
              :key="option.value"
              :label="option.label"
              :value="option.value"
            />
          </ElSelect>
        </div>
        <div class="toolbar-actions">
          <ElButton :loading="loading" @click="loadRoles">刷新</ElButton>
        </div>
      </div>

      <ApiErrorAlert v-if="loadError" :error="loadError" title="角色列表加载失败">
        <template #actions>
          <ElButton size="small" @click="loadRoles">重试</ElButton>
        </template>
      </ApiErrorAlert>

      <ElTable
        v-loading="loading"
        :data="filteredRoles"
        row-key="id"
        :empty-text="emptyText"
        class="data-table"
      >
        <ElTableColumn prop="code" label="角色编码" min-width="130">
          <template #default="{ row }"><code>{{ row.code }}</code></template>
        </ElTableColumn>
        <ElTableColumn prop="name" label="角色名称" min-width="150" />
        <ElTableColumn label="权限数" width="100">
          <template #default="{ row }">{{ permissionCount(row) }}</template>
        </ElTableColumn>
        <ElTableColumn prop="status" label="状态" width="90">
          <template #default="{ row }">
            <ElTag :type="statusTagType(row.status)" effect="plain">
              {{ row.status === 'ACTIVE' ? '启用' : '停用' }}
            </ElTag>
          </template>
        </ElTableColumn>
        <ElTableColumn prop="version" label="版本" width="80" />
        <ElTableColumn prop="updatedAt" label="更新时间" width="175">
          <template #default="{ row }">{{ formatDateTime(row.updatedAt) }}</template>
        </ElTableColumn>
        <ElTableColumn v-if="canWrite" label="操作" width="180" fixed="right">
          <template #default="{ row }">
            <ElButton link type="primary" @click="openEdit(row)">编辑</ElButton>
            <ElButton
              link
              type="primary"
              :disabled="permissionLoading || Boolean(permissionError)"
              @click="openPermissionDialog(row)"
            >
              分配权限
            </ElButton>
          </template>
        </ElTableColumn>
      </ElTable>

      <ApiErrorAlert
        v-if="permissionError"
        :error="permissionError"
        title="权限树加载失败"
        class="list-error"
      >
        <template #actions>
          <ElButton size="small" @click="loadPermissionTree">重试</ElButton>
        </template>
      </ApiErrorAlert>
    </ElCard>

    <ElDialog
      v-model="dialogVisible"
      :title="dialogTitle"
      width="min(640px, 94vw)"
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
        @submit.prevent
      >
        <ElRow :gutter="16">
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="角色编码" prop="code">
              <ElInput
                v-model="form.code"
                :disabled="saving || dialogMode === 'edit'"
                maxlength="64"
                placeholder="例如 SALES"
              />
            </ElFormItem>
          </ElCol>
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="角色名称" prop="name">
              <ElInput
                v-model="form.name"
                :disabled="saving"
                maxlength="100"
                placeholder="例如 销售人员"
              />
            </ElFormItem>
          </ElCol>
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="状态" prop="status">
              <ElSelect v-model="form.status" :disabled="saving" class="full-width">
                <ElOption
                  v-for="option in statusOptions"
                  :key="option.value"
                  :label="option.label"
                  :value="option.value"
                />
              </ElSelect>
            </ElFormItem>
          </ElCol>
        </ElRow>

        <template v-if="dialogMode === 'create'">
          <div class="tree-heading">
            <span>初始权限（可选）</span>
            <span class="muted-text">保存时会自动包含所选节点的上级目录。</span>
          </div>
          <ApiErrorAlert
            v-if="permissionError"
            :error="permissionError"
            title="权限树加载失败"
          >
            <template #actions>
              <ElButton size="small" @click="loadPermissionTree">重试</ElButton>
            </template>
          </ApiErrorAlert>
          <div v-loading="permissionLoading" class="tree-panel">
            <ElTree
              ref="createTreeRef"
              :data="permissionTree"
              node-key="id"
              :props="{ label: 'name', children: 'children' }"
              show-checkbox
              check-strictly
              default-expand-all
            />
          </div>
        </template>
        <p v-else class="form-hint">
          角色编码创建后不可修改；角色资料保存时会保留当前权限，权限请通过列表中的
          「分配权限」操作提交。
        </p>
      </ElForm>

      <template #footer>
        <ElButton :disabled="saving" @click="dialogVisible = false">取消</ElButton>
        <ElButton type="primary" :loading="saving" @click="submit">保存</ElButton>
      </template>
    </ElDialog>

    <ElDialog
      v-model="permissionDialogVisible"
      :title="`分配权限 · ${permissionTarget?.name ?? ''}`"
      width="min(640px, 94vw)"
      :close-on-click-modal="false"
      :close-on-press-escape="!permissionSaving"
      @closed="handlePermissionDialogClosed"
    >
      <ApiErrorAlert
        v-if="permissionErrorInDialog"
        :error="permissionErrorInDialog"
        title="权限保存失败"
      />
      <ApiErrorAlert
        v-if="permissionError"
        :error="permissionError"
        title="权限树加载失败"
      >
        <template #actions>
          <ElButton size="small" @click="loadPermissionTree">重试</ElButton>
        </template>
      </ApiErrorAlert>

      <div v-loading="permissionLoading" class="tree-panel tree-panel-large">
        <ElTree
          ref="permissionTreeRef"
          :data="permissionTree"
          node-key="id"
          :props="{ label: 'name', children: 'children' }"
          show-checkbox
          check-strictly
          default-expand-all
        />
      </div>
      <p class="form-hint">
        只提交勾选节点及其上级目录，调用
        <code>PUT /api/system/roles/{id}/permissions</code>。
      </p>

      <template #footer>
        <ElButton :disabled="permissionSaving" @click="permissionDialogVisible = false">
          取消
        </ElButton>
        <ElButton type="primary" :loading="permissionSaving" @click="savePermissions">
          保存权限
        </ElButton>
      </template>
    </ElDialog>
  </section>
</template>
