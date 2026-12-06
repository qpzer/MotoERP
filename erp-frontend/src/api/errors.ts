import axios from 'axios'
import type { ApiErrorBody, ApiFieldError } from './types'

export interface ApiErrorInit {
  status: number | null
  code: string
  message: string
  traceId?: string | null
  fieldErrors?: ApiFieldError[]
  network?: boolean
}

export class ApiError extends Error {
  readonly status: number | null
  readonly code: string
  readonly traceId: string | null
  readonly fieldErrors: ApiFieldError[]
  readonly network: boolean

  constructor(init: ApiErrorInit) {
    super(init.message)
    this.name = 'ApiError'
    this.status = init.status
    this.code = init.code
    this.traceId = init.traceId ?? null
    this.fieldErrors = init.fieldErrors ?? []
    this.network = init.network ?? false
  }
}

export function isApiError(value: unknown): value is ApiError {
  return value instanceof ApiError
}

const codeMessages: Record<string, string> = {
  IDEMPOTENCY_CONFLICT: '本次提交与之前使用同一幂等键的请求内容不同，请关闭表单后重新提交。',
  IDEMPOTENCY_IN_PROGRESS: '相同请求仍在处理中，请稍后刷新或重试。',
}

const statusMessages: Record<number, string> = {
  400: '请求参数不正确，请检查表单后重试。',
  401: '登录状态已失效，请重新登录。',
  403: '当前账号没有执行此操作的权限。',
  404: '请求的资源不存在。',
  409: '数据状态或版本已发生变化，请刷新后重试。',
  429: '请求过于频繁，请稍后再试。',
  500: '服务器处理请求失败，请稍后重试。',
  502: '网关无法连接后端服务，请稍后重试。',
  503: '依赖服务暂时不可用，请稍后重试。',
  504: '请求处理超时，请稍后重试。',
}

export function statusMessage(status: number | null, fallback?: string): string {
  if (fallback?.trim()) {
    return fallback.trim()
  }
  if (status === null) {
    return '无法连接网关，请确认 Gateway 已启动并且当前页面可以通过同源 /api 访问。'
  }
  return statusMessages[status] ?? `请求失败（HTTP ${status}）。`
}

export function toApiError(value: unknown): ApiError {
  if (isApiError(value)) {
    return value
  }
  if (axios.isAxiosError(value)) {
    const response = value.response
    const body = parseBody(response?.data)
    const headers = response?.headers as Record<string, unknown> | undefined
    const traceId = body?.traceId ?? parseTraceparent(headers?.traceparent)

    if (!response) {
      const timeout = value.code === 'ECONNABORTED'
      return new ApiError({
        status: null,
        code: timeout ? 'REQUEST_TIMEOUT' : 'NETWORK_ERROR',
        message: timeout
          ? '请求超时，请稍后重试。'
          : '无法连接网关，请确认 Gateway 已启动并且当前页面可以通过同源 /api 访问。',
        traceId,
        network: true,
      })
    }

    const status = response.status
    const fieldErrors = parseFieldErrors(body?.fieldErrors)
    const code = body?.code?.trim() || `HTTP_${status}`
    const message =
      codeMessages[code] ??
      (fieldErrors.length > 0 && !body?.message
        ? '请求参数校验失败，请检查表单字段。'
        : statusMessage(status, body?.message))
    return new ApiError({
      status,
      code,
      message,
      traceId,
      fieldErrors,
    })
  }
  if (value instanceof Error) {
    return new ApiError({
      status: null,
      code: 'UNKNOWN_ERROR',
      message: value.message || '操作失败，请稍后重试。',
    })
  }
  return new ApiError({
    status: null,
    code: 'UNKNOWN_ERROR',
    message: '操作失败，请稍后重试。',
  })
}

function parseBody(data: unknown): ApiErrorBody | null {
  if (!data || typeof data !== 'object') {
    return null
  }
  const candidate = data as ApiErrorBody
  return {
    code: typeof candidate.code === 'string' ? candidate.code : undefined,
    message: typeof candidate.message === 'string' ? candidate.message : undefined,
    traceId: typeof candidate.traceId === 'string' ? candidate.traceId : null,
    fieldErrors: Array.isArray(candidate.fieldErrors) ? candidate.fieldErrors : [],
  }
}

function parseFieldErrors(value: unknown): ApiFieldError[] {
  if (!Array.isArray(value)) {
    return []
  }
  return value
    .filter((item): item is ApiFieldError => {
      if (!item || typeof item !== 'object') {
        return false
      }
      const candidate = item as Partial<ApiFieldError>
      return typeof candidate.field === 'string' && typeof candidate.message === 'string'
    })
    .map((item) => ({ field: item.field, message: item.message }))
}

function parseTraceparent(value: unknown): string | null {
  if (typeof value !== 'string') {
    return null
  }
  const parts = value.split('-')
  if (parts.length !== 4) {
    return null
  }
  const traceId = parts[1]
  return /^[0-9a-f]{32}$/i.test(traceId) && !/^0{32}$/.test(traceId) ? traceId.toLowerCase() : null
}
