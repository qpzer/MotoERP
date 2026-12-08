<script setup lang="ts">
import { computed, reactive, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import {
  ElAlert,
  ElButton,
  ElForm,
  ElFormItem,
  ElInput,
  ElMessage,
} from 'element-plus'
import type { FormInstance, FormRules } from 'element-plus'
import { toApiError, type ApiError } from '../api/errors'
import ApiErrorAlert from '../components/ApiErrorAlert.vue'
import { useAuthStore } from '../stores/auth'
import { useErrorStore } from '../stores/error'

const route = useRoute()
const router = useRouter()
const auth = useAuthStore()
const errorStore = useErrorStore()

const formRef = ref<FormInstance | null>(null)
const form = reactive({
  username: '',
  password: '',
})
const rules: FormRules = {
  username: [
    { required: true, message: '请输入用户名', trigger: 'blur' },
    { max: 64, message: '用户名不能超过 64 个字符', trigger: 'blur' },
  ],
  password: [
    { required: true, message: '请输入密码', trigger: 'blur' },
    { max: 72, message: '密码不能超过 72 个字符', trigger: 'blur' },
  ],
}
const submitting = ref(false)
const loginError = ref<ApiError | null>(null)

const reasonText = computed(() => {
  if (route.query.reason === 'expired') {
    return '登录状态已失效，请重新登录。'
  }
  if (route.query.reason === 'unavailable') {
    return '暂时无法确认登录状态，请重新登录。'
  }
  return ''
})

function safeRedirect(): string {
  const redirect = route.query.redirect
  if (typeof redirect !== 'string' || !redirect.startsWith('/') || redirect.startsWith('//')) {
    return '/workspace'
  }
  return redirect.startsWith('/login') ? '/workspace' : redirect
}

async function submit(): Promise<void> {
  if (submitting.value) {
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

  submitting.value = true
  loginError.value = null
  try {
    const user = await auth.login(form.username.trim(), form.password)
    errorStore.clear()
    ElMessage.success(`欢迎，${user.displayName}`)
    await router.replace(safeRedirect())
  } catch (error) {
    loginError.value = toApiError(error)
  } finally {
    submitting.value = false
  }
}
</script>

<template>
  <div class="login-page">
    <div class="login-panel">
      <div class="login-brand">
        <span class="login-mark">M</span>
        <div>
          <h1>MotoERP</h1>
          <p>轻量 ERP · 生产与业务看板</p>
        </div>
      </div>

      <ElAlert
        v-if="reasonText"
        :title="reasonText"
        type="warning"
        :closable="false"
        show-icon
        class="login-reason"
      />

      <ApiErrorAlert
        v-if="loginError"
        :error="loginError"
        title="登录失败"
        class="login-error"
      />

      <ElForm
        ref="formRef"
        :model="form"
        :rules="rules"
        label-position="top"
        @submit.prevent
      >
        <ElFormItem label="用户名" prop="username">
          <ElInput
            v-model="form.username"
            autocomplete="username"
            maxlength="64"
            placeholder="请输入用户名"
            :disabled="submitting"
            @keyup.enter="submit"
          />
        </ElFormItem>

        <ElFormItem label="密码" prop="password">
          <ElInput
            v-model="form.password"
            type="password"
            show-password
            autocomplete="current-password"
            maxlength="72"
            placeholder="请输入密码"
            :disabled="submitting"
            @keyup.enter="submit"
          />
        </ElFormItem>

        <ElButton
          class="login-submit"
          type="primary"
          :loading="submitting"
          @click="submit"
        >
          登录
        </ElButton>
      </ElForm>

      <p class="login-note">
        账号由系统管理员分配。登录令牌只保存在当前浏览器标签页的 sessionStorage，
        关闭标签页后失效；页面不会显示或保存密码哈希。
      </p>
    </div>
  </div>
</template>
