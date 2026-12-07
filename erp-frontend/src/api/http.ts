import axios, { type AxiosRequestConfig } from 'axios'
import { clearToken, readToken } from '../auth/session'
import { ApiError, toApiError } from './errors'
import type { ApiEnvelope } from './types'

const http = axios.create({
  baseURL: '/api',
  timeout: 15000,
  headers: { Accept: 'application/json' },
})

let unauthorizedHandler: (() => void) | null = null

export function setUnauthorizedHandler(handler: () => void): void {
  unauthorizedHandler = handler
}

http.interceptors.request.use((config) => {
  const token = readToken()
  const isLoginRequest = config.url?.includes('/auth/login') ?? false
  if (token && !isLoginRequest) {
    config.headers.set('Authorization', `Bearer ${token}`)
  }
  return config
})

http.interceptors.response.use(
  (response) => response,
  (error: unknown) => {
    const apiError = toApiError(error)
    if (apiError.status === 401) {
      clearToken()
      unauthorizedHandler?.()
    }
    return Promise.reject(apiError)
  },
)

export interface HttpResult<T> {
  data: T
  status: number
}

export async function requestWithStatus<T>(
  config: AxiosRequestConfig,
  idempotencyKey?: string,
): Promise<HttpResult<T>> {
  const headers: Record<string, string> = {
    ...(config.headers as Record<string, string> | undefined),
  }
  if (idempotencyKey) {
    headers['Idempotency-Key'] = idempotencyKey
  }

  const response = await http.request<ApiEnvelope<T>>({ ...config, headers })
  const body = response.data
  if (body && typeof body === 'object' && 'code' in body) {
    if (body.code !== 'OK') {
      throw new ApiError({
        status: response.status,
        code: body.code,
        message: body.message || '请求未成功。',
        traceId: body.traceId ?? null,
      })
    }
    return { data: body.data, status: response.status }
  }
  return { data: body as unknown as T, status: response.status }
}

export async function request<T>(config: AxiosRequestConfig, idempotencyKey?: string): Promise<T> {
  const result = await requestWithStatus<T>(config, idempotencyKey)
  return result.data
}
