import { computed, ref } from 'vue'
import { defineStore } from 'pinia'
import { fetchCurrentUser, login as loginRequest, logout as logoutRequest } from '../api/auth'
import { toApiError, type ApiError } from '../api/errors'
import type { CurrentUser, MenuNode } from '../api/types'
import { clearToken, readToken, writeToken } from '../auth/session'

export const useAuthStore = defineStore('auth', () => {
  const token = ref<string | null>(readToken())
  const user = ref<CurrentUser | null>(null)
  const profileError = ref<ApiError | null>(null)
  let profilePromise: Promise<CurrentUser> | null = null

  const isAuthenticated = computed(() => Boolean(token.value))
  const roles = computed(() => user.value?.roles ?? [])
  const authorities = computed(() => user.value?.authorities ?? [])
  const menus = computed<MenuNode[]>(() => user.value?.menus ?? [])

  async function login(username: string, password: string): Promise<CurrentUser> {
    const response = await loginRequest({ username, password })
    writeToken(response.accessToken)
    token.value = response.accessToken
    user.value = response.user
    profileError.value = null
    return response.user
  }

  async function ensureProfile(force = false): Promise<CurrentUser> {
    if (!token.value) {
      throw new Error('当前标签页没有登录令牌。')
    }
    if (user.value && !force) {
      return user.value
    }
    if (profilePromise) {
      return profilePromise
    }
    profilePromise = fetchCurrentUser()
      .then((profile) => {
        user.value = profile
        profileError.value = null
        return profile
      })
      .catch((error: unknown) => {
        profileError.value = toApiError(error)
        throw error
      })
      .finally(() => {
        profilePromise = null
      })
    return profilePromise
  }

  async function logout(): Promise<void> {
    try {
      await logoutRequest()
    } finally {
      clearSession()
    }
  }

  function clearSession(): void {
    clearToken()
    token.value = null
    user.value = null
    profileError.value = null
    profilePromise = null
  }

  function hasAuthority(code: string | undefined): boolean {
    return Boolean(code && user.value?.authorities.includes(code))
  }

  return {
    token,
    user,
    profileError,
    isAuthenticated,
    roles,
    authorities,
    menus,
    login,
    logout,
    ensureProfile,
    clearSession,
    hasAuthority,
  }
})
