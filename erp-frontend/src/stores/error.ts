import { ref } from 'vue'
import { defineStore } from 'pinia'
import type { ApiError } from '../api/errors'

export const useErrorStore = defineStore('api-error', () => {
  const lastError = ref<ApiError | null>(null)

  function push(error: ApiError): void {
    lastError.value = error
  }

  function clear(): void {
    lastError.value = null
  }

  return {
    lastError,
    push,
    clear,
  }
})
