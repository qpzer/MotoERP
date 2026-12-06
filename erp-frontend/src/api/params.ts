import type { PageQuery } from './types'

export function pageParams(query: PageQuery): Record<string, string | number> {
  const params: Record<string, string | number> = {
    page: query.page,
    size: query.size,
  }
  if (query.keyword?.trim()) {
    params.keyword = query.keyword.trim()
  }
  if (query.status) {
    params.status = query.status
  }
  if (query.sort) {
    params.sort = query.sort
  }
  return params
}
