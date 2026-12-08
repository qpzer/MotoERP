<script setup lang="ts">
import { computed, nextTick, reactive, ref } from 'vue'
import {
  ElButton,
  ElCard,
  ElDialog,
  ElForm,
  ElFormItem,
  ElInput,
  ElMessage,
  ElSwitch,
  ElTable,
  ElTableColumn,
  ElTag,
} from 'element-plus'
import type { FormInstance, FormRules } from 'element-plus'
import {
  createContact,
  listContacts,
  type ContactCreatePayload,
  type ContactRecord,
} from '../api/crm'
import { toApiError, type ApiError } from '../api/errors'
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
const canWrite = computed(() => auth.hasAuthority('crm:contact:write'))
const canReadCustomer = computed(() => auth.hasAuthority('crm:customer:read'))

const customerId = ref<number | null>(null)
const contacts = ref<ContactRecord[]>([])
const loading = ref(false)
const loadError = ref<ApiError | null>(null)
const hasLoaded = ref(false)
let loadToken = 0

const dialogVisible = ref(false)
const formRef = ref<FormInstance | null>(null)
const form = reactive({
  name: '',
  phone: '',
  email: '',
  position: '',
  isPrimary: false,
})
const formError = ref<ApiError | null>(null)
const saving = ref(false)
const saveKey = ref('')

function validateOptionalEmail(
  _rule: unknown,
  value: unknown,
  callback: (error?: Error) => void,
): void {
  const text = typeof value === 'string' ? value.trim() : ''
  if (!text || /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(text)) {
    callback()
    return
  }
  callback(new Error('请输入正确的邮箱地址'))
}

const rules: FormRules = {
  name: [
    { required: true, message: '请输入联系人姓名', trigger: 'blur' },
    { max: 100, message: '姓名不能超过 100 个字符', trigger: 'blur' },
  ],
  phone: [{ max: 64, message: '电话不能超过 64 个字符', trigger: 'blur' }],
  email: [
    { max: 160, message: '邮箱不能超过 160 个字符', trigger: 'blur' },
    { validator: validateOptionalEmail, trigger: 'blur' },
  ],
  position: [{ max: 100, message: '职位不能超过 100 个字符', trigger: 'blur' }],
}

function handleCustomerChange(id: number | null): void {
  customerId.value = id
  contacts.value = []
  loadError.value = null
  hasLoaded.value = false
  if (id !== null) {
    void loadContacts()
  }
}

async function loadContacts(): Promise<void> {
  if (customerId.value === null || !canReadCustomer.value) {
    contacts.value = []
    hasLoaded.value = false
    return
  }
  const token = ++loadToken
  loading.value = true
  loadError.value = null
  try {
    const result = await listContacts(customerId.value)
    if (token !== loadToken) {
      return
    }
    contacts.value = result
    hasLoaded.value = true
  } catch (error) {
    if (token !== loadToken) {
      return
    }
    loadError.value = toApiError(error)
    notifyApiError(error)
  } finally {
    if (token === loadToken) {
      loading.value = false
    }
  }
}

function openCreate(): void {
  if (customerId.value === null || !canWrite.value || !canReadCustomer.value) {
    return
  }
  form.name = ''
  form.phone = ''
  form.email = ''
  form.position = ''
  form.isPrimary = false
  formError.value = null
  saveKey.value = createIdempotencyKey()
  dialogVisible.value = true
  void nextTick(() => formRef.value?.clearValidate())
}

async function submit(): Promise<void> {
  if (saving.value) {
    return
  }
  const formInstance = formRef.value
  if (!formInstance || customerId.value === null) {
    return
  }
  const valid = await formInstance.validate().catch(() => false)
  if (!valid) {
    return
  }
  const payload: ContactCreatePayload = {
    name: form.name.trim(),
    phone: form.phone.trim() || null,
    email: form.email.trim() || null,
    position: form.position.trim() || null,
    isPrimary: form.isPrimary,
  }
  saving.value = true
  formError.value = null
  try {
    await createContact(customerId.value, payload, saveKey.value)
    ElMessage.success('联系人创建成功')
    saveKey.value = ''
    dialogVisible.value = false
    await loadContacts()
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
}

function primaryText(value: boolean): string {
  return value ? '主要联系人' : '普通联系人'
}
</script>

<template>
  <section class="page">
    <div class="page-heading">
      <div>
        <h1>联系人管理</h1>
        <p>
          先选择客户，再查询或新增该客户的联系人。联系人只追加，不在本页提供编辑或删除。
        </p>
      </div>
      <ElButton
        v-if="canWrite && canReadCustomer"
        type="primary"
        :disabled="customerId === null"
        @click="openCreate"
      >
        新增联系人
      </ElButton>
    </div>

    <ElCard class="data-card">
      <div class="toolbar">
        <div class="toolbar-fields">
          <RemoteEntitySelect
            v-if="canReadCustomer"
            v-model="customerId"
            entity="customer"
            placeholder="选择客户"
            class="keyword-input"
            @change="handleCustomerChange"
          />
        </div>
        <div class="toolbar-actions">
          <ElButton
            :loading="loading"
            :disabled="customerId === null"
            @click="loadContacts"
          >
            刷新
          </ElButton>
        </div>
      </div>

      <div v-if="!canReadCustomer" class="placeholder-panel">
        当前账号缺少 crm:customer:read，无法查询客户联系人；本页不会主动请求客户列表。
      </div>
      <div v-else-if="customerId === null" class="placeholder-panel">
        请选择客户后查询联系人。
      </div>
      <template v-else>
        <ApiErrorAlert
          v-if="loadError"
          :error="loadError"
          title="联系人加载失败"
        >
          <template #actions>
            <ElButton size="small" @click="loadContacts">重试</ElButton>
          </template>
        </ApiErrorAlert>

        <ElTable
          v-loading="loading"
          :data="contacts"
          row-key="id"
          :empty-text="loadError ? '联系人加载失败' : hasLoaded ? '该客户暂无联系人' : '正在加载联系人'"
          class="data-table"
        >
          <ElTableColumn prop="name" label="姓名" min-width="130" />
          <ElTableColumn prop="phone" label="电话" min-width="140">
            <template #default="{ row }">{{ row.phone || '-' }}</template>
          </ElTableColumn>
          <ElTableColumn prop="email" label="邮箱" min-width="190">
            <template #default="{ row }">{{ row.email || '-' }}</template>
          </ElTableColumn>
          <ElTableColumn prop="position" label="职位" min-width="130">
            <template #default="{ row }">{{ row.position || '-' }}</template>
          </ElTableColumn>
          <ElTableColumn label="主要联系人" width="120">
            <template #default="{ row }">
              <ElTag :type="row.isPrimary ? 'success' : 'info'" effect="plain">
                {{ primaryText(Boolean(row.isPrimary)) }}
              </ElTag>
            </template>
          </ElTableColumn>
          <ElTableColumn label="更新时间" width="175">
            <template #default="{ row }">{{ formatDateTime(row.updatedAt ?? row.createdAt) }}</template>
          </ElTableColumn>
        </ElTable>
      </template>
    </ElCard>

    <ElDialog
      v-model="dialogVisible"
      title="新增联系人"
      width="min(560px, 94vw)"
      :close-on-click-modal="false"
      :close-on-press-escape="!saving"
      @closed="handleDialogClosed"
    >
      <ApiErrorAlert v-if="formError" :error="formError" title="联系人创建失败" />

      <ElForm
        ref="formRef"
        :model="form"
        :rules="rules"
        label-position="top"
        @submit.prevent
      >
        <ElFormItem label="姓名" prop="name">
          <ElInput v-model="form.name" maxlength="100" :disabled="saving" />
        </ElFormItem>
        <ElFormItem label="电话" prop="phone">
          <ElInput v-model="form.phone" maxlength="64" :disabled="saving" />
        </ElFormItem>
        <ElFormItem label="邮箱" prop="email">
          <ElInput v-model="form.email" maxlength="160" :disabled="saving" />
        </ElFormItem>
        <ElFormItem label="职位" prop="position">
          <ElInput v-model="form.position" maxlength="100" :disabled="saving" />
        </ElFormItem>
        <ElFormItem label="主要联系人">
          <ElSwitch v-model="form.isPrimary" :disabled="saving" />
          <span class="form-hint">
            主要联系人规则由后端在同一客户内校验。
          </span>
        </ElFormItem>
      </ElForm>

      <template #footer>
        <ElButton :disabled="saving" @click="dialogVisible = false">取消</ElButton>
        <ElButton type="primary" :loading="saving" @click="submit">保存</ElButton>
      </template>
    </ElDialog>
  </section>
</template>
