import { request } from './http'
import { pageParams } from './params'
import type { MasterRecord, PageQuery, PageResult } from './types'

export interface CrudApi {
  list(query: PageQuery): Promise<PageResult<MasterRecord>>
  get(id: number): Promise<MasterRecord>
  create(payload: Record<string, unknown>, idempotencyKey: string): Promise<MasterRecord>
  update(
    id: number,
    payload: Record<string, unknown>,
    idempotencyKey: string,
  ): Promise<MasterRecord>
}

function crud(basePath: string): CrudApi {
  return {
    list(query) {
      return request<PageResult<MasterRecord>>({
        url: basePath,
        method: 'GET',
        params: pageParams(query),
      })
    },
    get(id) {
      return request<MasterRecord>({
        url: `${basePath}/${id}`,
        method: 'GET',
      })
    },
    create(payload, idempotencyKey) {
      return request<MasterRecord>(
        {
          url: basePath,
          method: 'POST',
          data: payload,
        },
        idempotencyKey,
      )
    },
    update(id, payload, idempotencyKey) {
      return request<MasterRecord>(
        {
          url: `${basePath}/${id}`,
          method: 'PUT',
          data: payload,
        },
        idempotencyKey,
      )
    },
  }
}

export const customerApi = crud('/crm/customers')
export const supplierApi = crud('/purchase/suppliers')
export const itemApi = crud('/inventory/items')
export const warehouseApi = crud('/inventory/warehouses')

export function fetchItemOptions(keyword = ''): Promise<PageResult<MasterRecord>> {
  return itemApi.list({
    page: 1,
    size: 100,
    keyword: keyword || undefined,
    status: 'ACTIVE',
    sort: 'code,asc',
  })
}
