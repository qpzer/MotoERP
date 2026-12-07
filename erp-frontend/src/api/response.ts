import type { PageResult } from './types'

export function asList<T>(data: T[] | PageResult<T> | null | undefined): T[] {
  if (Array.isArray(data)) {
    return data
  }
  return data && Array.isArray(data.content) ? data.content : []
}

export function asPage<T>(
  data: T[] | PageResult<T> | null | undefined,
  page = 1,
  size = 20,
): PageResult<T> {
  if (Array.isArray(data)) {
    return {
      content: data,
      page,
      size,
      total: data.length,
      totalPages: data.length > 0 ? 1 : 0,
    }
  }
  if (data && Array.isArray(data.content)) {
    return data
  }
  return {
    content: [],
    page,
    size,
    total: 0,
    totalPages: 0,
  }
}
