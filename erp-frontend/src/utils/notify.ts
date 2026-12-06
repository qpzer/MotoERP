import { ElMessage } from 'element-plus'
import { toApiError, type ApiError } from '../api/errors'
import { useErrorStore } from '../stores/error'

export function notifyApiError(error: unknown): ApiError {
  const apiError = toApiError(error)
  useErrorStore().push(apiError)
  ElMessage.error({
    message: apiError.message,
    duration: 6000,
    grouping: true,
  })
  return apiError
}
