<script setup lang="ts">
import { computed, onMounted, reactive, ref } from 'vue'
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
import { toApiError, type ApiError } from '../api/errors'
import {
  assignUserRoles,
  createUser,
  listRoles,
  listUsers,
  updateUser,
  type RoleRow,
  type UpdateUserPayload,
  type UserRow,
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

const sortOptions = [
  { label: '创建时间（新→旧）', value: 'createdAt,desc' },
  { label: '创建时间（旧→新）', value: 'createdAt,asc' },
  { label: '用户名（A→Z）', value: 'username,asc' },
  { label: '用户名（Z→A）', value: 'username,desc' },
]

const auth = useAuthStore()
const canWrite = computed(() => auth.hasAuthority('system:user:write'))

const rows = ref<UserRow[]>([])
const total = ref(0)
const page = ref(1)
const size = ref(10)
const keyword = ref('')
const sort = ref(sortOptions[0].value)
const loading = ref(false)
const loadError = ref<ApiError | null>(null)
const hasLoaded = ref(false)

const roles = ref<RoleRow[]>([])
const rolesLoading = ref(false)
const rolesError = ref<ApiError | null>(null)

const dialogVisible = ref(false)
const dialogMode = ref<'create' | 'edit'>('create')
const editing = ref<UserRow | null>(null)
const formRef = ref<FormInstance | null>(null)
const form = reactive({
  username: '',
  displayName: '',
  password: '',
  status: 'ACTIVE',
  roleIds: [] as number[],
})
const formError = ref<ApiError | null>(null)
const saving = ref(false)
const saveKey = ref('')

const roleDialogVisible = ref(false)
const roleTarget = ref<UserRow | null>(null)
const roleIds = ref<number[]>([])
const roleError = ref<ApiError | null>(null)
const roleSaving = ref(false)
const roleSaveKey = ref('')

const dialogTitle = computed(() =>
  dialogMode.value === 'create' ? '新建用户' : '编辑用户',
)

const emptyText = computed(() => {
  if (loadError.value) {
    return '用户加载失败'
  }
  return hasLoaded.value ? '暂无用户数据' : '正在加载用户'
})

function validatePassword(
  _rule: unknown,
  value: unknown,
  callback: (error?: Error) => void,
): void {
  const text = typeof value === 'string' ? value : ''
  if (dialogMode.value === 'create' && !text) {
    callback(new Error('请输入密码'))
    return
  }
  if (text && (text.length < 8 || text.length > 72)) {
    callback(new Error('密码长度需为 8–72 个字符'))
    return
  }
  callback()
}

const rules = computed<FormRules>(() => {
  const result: FormRules = {
    username: [
      { required: true, message: '请输入用户名', trigger: 'blur' },
      { max: 64, message: '用户名不能超过 64 个字符', trigger: 'blur' },
    ],
    displayName: [
      { required: true, message: '请输入显示名称', trigger: 'blur' },
      { max: 100, message: '显示名称不能超过 100 个字符', trigger: 'blur' },
    ],
    status: [{ required: true, message: '请选择状态', trigger: 'change' }],
  }
  const passwordRule: FormItemRule = {
    validator: validatePassword,
    trigger: 'blur',
  }
  result.password = [passwordRule]
  result.roleIds =
    dialogMode.value === 'create'
      ? [
          {
            type: 'array',
            required: true,
            min: 1,
            message: '请至少选择一个角色',
            trigger: 'change',
          },
        ]
      : []
  return result
})

onMounted(() => {
  void loadUsers()
  if (canWrite.value) {
    void loadRoles()
  }
})

async function loadUsers(): Promise<void> {
  loading.value = true
  loadError.value = null
  try {
    const result = await listUsers({
      page: page.value,
      size: size.value,
      keyword: keyword.value,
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

async function loadRoles(): Promise<void> {
  rolesLoading.value = true
  rolesError.value = null
  try {
    roles.value = await listRoles()
  } catch (error) {
    rolesError.value = toApiError(error)
    notifyApiError(error)
  } finally {
    rolesLoading.value = false
  }
}

function search(): void {
  page.value = 1
  void loadUsers()
}

function resetFilters(): void {
  keyword.value = ''
  sort.value = sortOptions[0].value
  page.value = 1
  void loadUsers()
}

function handleCurrentChange(): void {
  void loadUsers()
}

function handleSizeChange(): void {
  page.value = 1
  void loadUsers()
}

function openCreate(): void {
  dialogMode.value = 'create'
  editing.value = null
  form.username = ''
  form.displayName = ''
  form.password = ''
  form.status = 'ACTIVE'
  form.roleIds = []
  formError.value = null
  saveKey.value = createIdempotencyKey()
  dialogVisible.value = true
}

function openEdit(row: unknown): void {
  const user = row as UserRow
  dialogMode.value = 'edit'
  editing.value = user
  form.username = user.username
  form.displayName = user.displayName
  form.password = ''
  form.status = user.status
  form.roleIds = [...(user.roleIds ?? [])]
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
      await createUser(
        {
          username: form.username.trim(),
          displayName: form.displayName.trim(),
          password: form.password,
          status: form.status,
          roleIds: [...form.roleIds],
        },
        saveKey.value,
      )
      ElMessage.success('用户创建成功')
    } else if (editing.value) {
      const payload: UpdateUserPayload = {
        version: editing.value.version,
        displayName: form.displayName.trim(),
        status: form.status,
        roleIds: [...(editing.value.roleIds ?? [])],
      }
      if (form.password) {
        payload.password = form.password
      }
      await updateUser(editing.value.id, payload, saveKey.value)
      ElMessage.success('用户保存成功')
    }
    saveKey.value = ''
    dialogVisible.value = false
    await loadUsers()
  } catch (error) {
    formError.value = toApiError(error)
    notifyApiError(error)
    if (shouldRotateIdempotencyKey(formError.value)) {
      saveKey.value = createIdempotencyKey()
    }
    if (formError.value.status === 409) {
      await loadUsers()
    }
  } finally {
    saving.value = false
  }
}

function openRoleDialog(row: unknown): void {
  const user = row as UserRow
  roleTarget.value = user
  roleIds.value = [...(user.roleIds ?? [])]
  roleError.value = null
  roleSaveKey.value = createIdempotencyKey()
  roleDialogVisible.value = true
}

async function saveRoles(): Promise<void> {
  if (roleSaving.value || !roleTarget.value) {
    return
  }
  roleSaving.value = true
  roleError.value = null
  try {
    await assignUserRoles(roleTarget.value.id, [...roleIds.value], roleSaveKey.value)
    ElMessage.success('用户角色已更新')
    roleSaveKey.value = ''
    roleDialogVisible.value = false
    await loadUsers()
  } catch (error) {
    roleError.value = toApiError(error)
    notifyApiError(error)
    if (shouldRotateIdempotencyKey(roleError.value)) {
      roleSaveKey.value = createIdempotencyKey()
    }
  } finally {
    roleSaving.value = false
  }
}

function handleDialogClosed(): void {
  formRef.value?.clearValidate()
  formError.value = null
  saveKey.value = ''
  form.password = ''
}

function handleRoleDialogClosed(): void {
  roleError.value = null
  roleSaveKey.value = ''
}

function roleName(code: string): string {
  return roles.value.find((role) => role.code === code)?.name ?? code
}

function statusTagType(value: string): 'success' | 'info' {
  return value === 'ACTIVE' ? 'success' : 'info'
}
</script>

<template>
  <section class="page">
    <div class="page-heading">
      <div>
        <h1>用户管理</h1>
        <p>
          管理员可创建用户、修改显示名称/状态/密码并分配角色。密码只在保存时提交，
          接口和页面都不会返回或回显密码哈希。
        </p>
      </div>
      <ElButton v-if="canWrite" type="primary" @click="openCreate">新建用户</ElButton>
    </div>

    <ElCard class="data-card">
      <div class="toolbar">
        <div class="toolbar-fields">
          <ElInput
            v-model="keyword"
            class="keyword-input"
            clearable
            placeholder="搜索用户名或显示名称"
            @keyup.enter="search"
          />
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

      <ApiErrorAlert v-if="loadError" :error="loadError" title="用户列表加载失败">
        <template #actions>
          <ElButton size="small" @click="loadUsers">重试</ElButton>
        </template>
      </ApiErrorAlert>

      <ElTable
        v-loading="loading"
        :data="rows"
        row-key="id"
        :empty-text="emptyText"
        class="data-table"
      >
        <ElTableColumn prop="username" label="用户名" min-width="130">
          <template #default="{ row }">
            <code>{{ row.username }}</code>
          </template>
        </ElTableColumn>
        <ElTableColumn prop="displayName" label="显示名称" min-width="140" />
        <ElTableColumn prop="roles" label="角色" min-width="180">
          <template #default="{ row }">
            <div class="tag-list">
              <ElTag
                v-for="code in row.roles"
                :key="code"
                size="small"
                type="info"
                effect="plain"
              >
                {{ roleName(code) }}
              </ElTag>
              <span v-if="!row.roles?.length">-</span>
            </div>
          </template>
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
        <ElTableColumn v-if="canWrite" label="操作" width="150" fixed="right">
          <template #default="{ row }">
            <ElButton link type="primary" @click="openEdit(row)">编辑</ElButton>
            <ElButton link type="primary" @click="openRoleDialog(row)">角色</ElButton>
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
      width="min(580px, 94vw)"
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
        <ApiErrorAlert
          v-if="dialogMode === 'create' && rolesError"
          :error="rolesError"
          title="角色列表加载失败"
          class="dialog-error"
        >
          <template #actions>
            <ElButton size="small" @click="loadRoles">重试</ElButton>
          </template>
        </ApiErrorAlert>

        <ElRow :gutter="16">
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="用户名" prop="username">
              <ElInput
                v-model="form.username"
                :disabled="saving || dialogMode === 'edit'"
                maxlength="64"
                placeholder="请输入用户名"
              />
            </ElFormItem>
          </ElCol>
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="显示名称" prop="displayName">
              <ElInput
                v-model="form.displayName"
                :disabled="saving"
                maxlength="100"
                placeholder="请输入显示名称"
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
          <ElCol :xs="24" :sm="12">
            <ElFormItem label="密码" prop="password">
              <ElInput
                v-model="form.password"
                type="password"
                show-password
                autocomplete="new-password"
                :disabled="saving"
                maxlength="72"
                :placeholder="
                  dialogMode === 'create' ? '至少 8 个字符' : '留空表示不修改密码'
                "
              />
            </ElFormItem>
          </ElCol>
          <ElCol v-if="dialogMode === 'create'" :span="24">
            <ElFormItem label="角色" prop="roleIds">
              <ElSelect
                v-model="form.roleIds"
                multiple
                collapse-tags
                collapse-tags-tooltip
                :disabled="saving || Boolean(rolesError)"
                :loading="rolesLoading"
                placeholder="请选择角色"
                class="full-width"
              >
                <ElOption
                  v-for="role in roles"
                  :key="role.id"
                  :label="`${role.name}（${role.code}${role.status === 'ACTIVE' ? '' : ' · 停用'}）`"
                  :value="role.id"
                  :disabled="role.status !== 'ACTIVE'"
                />
              </ElSelect>
            </ElFormItem>
          </ElCol>
        </ElRow>
        <p class="form-hint">
          编辑已有用户时，角色请通过列表中的「角色」操作单独分配。
        </p>
      </ElForm>

      <template #footer>
        <ElButton :disabled="saving" @click="dialogVisible = false">取消</ElButton>
        <ElButton type="primary" :loading="saving" @click="submit">保存</ElButton>
      </template>
    </ElDialog>

    <ElDialog
      v-model="roleDialogVisible"
      :title="`分配角色 · ${roleTarget?.displayName ?? ''}`"
      width="min(520px, 94vw)"
      :close-on-click-modal="false"
      :close-on-press-escape="!roleSaving"
      @closed="handleRoleDialogClosed"
    >
      <ApiErrorAlert v-if="roleError" :error="roleError" title="角色分配失败" />
      <ApiErrorAlert v-if="rolesError" :error="rolesError" title="角色列表加载失败">
        <template #actions>
          <ElButton size="small" @click="loadRoles">重试</ElButton>
        </template>
      </ApiErrorAlert>

      <ElSelect
        v-model="roleIds"
        multiple
        collapse-tags
        collapse-tags-tooltip
        :disabled="roleSaving || Boolean(rolesError)"
        :loading="rolesLoading"
        placeholder="请选择角色"
        class="full-width"
      >
        <ElOption
          v-for="role in roles"
          :key="role.id"
          :label="`${role.name}（${role.code}${role.status === 'ACTIVE' ? '' : ' · 停用'}）`"
          :value="role.id"
          :disabled="role.status !== 'ACTIVE'"
        />
      </ElSelect>
      <p class="form-hint">
        保存只调用 <code>PUT /api/system/users/{id}/roles</code>，不会改动其他用户字段。
      </p>

      <template #footer>
        <ElButton :disabled="roleSaving" @click="roleDialogVisible = false">取消</ElButton>
        <ElButton
          type="primary"
          :loading="roleSaving"
          :disabled="Boolean(rolesError) || rolesLoading || roleIds.length === 0"
          @click="saveRoles"
        >
          保存角色
        </ElButton>
      </template>
    </ElDialog>
  </section>
</template>
