import { request } from './http'
import { pageParams } from './params'
import type { PageQuery, PageResult } from './types'

export interface BomLine {
  id: number
  lineNo: number
  componentItemId: number
  componentCode: string
  componentName: string
  unit: string
  quantity: number
}

export interface BomRecord {
  id: number
  productItemId: number
  productCode: string
  productName: string
  bomVersion: number
  status: string
  remark: string | null
  version: number
  createdAt?: string
  updatedAt?: string
  lines?: BomLine[]
}

export interface BomLinePayload {
  componentItemId: number
  quantity: number
}

export interface BomSavePayload {
  productItemId: number
  bomVersion: number
  remark: string | null
  version?: number
  lines: BomLinePayload[]
}

export function listBoms(query: PageQuery): Promise<PageResult<BomRecord>> {
  return request<PageResult<BomRecord>>({
    url: '/mes/boms',
    method: 'GET',
    params: pageParams(query),
  })
}

export function getBom(id: number): Promise<BomRecord> {
  return request<BomRecord>({
    url: `/mes/boms/${id}`,
    method: 'GET',
  })
}

export function createBom(payload: BomSavePayload, idempotencyKey: string): Promise<BomRecord> {
  return request<BomRecord>(
    {
      url: '/mes/boms',
      method: 'POST',
      data: payload,
    },
    idempotencyKey,
  )
}

export function updateBom(
  id: number,
  payload: BomSavePayload,
  idempotencyKey: string,
): Promise<BomRecord> {
  return request<BomRecord>(
    {
      url: `/mes/boms/${id}`,
      method: 'PUT',
      data: payload,
    },
    idempotencyKey,
  )
}

export function activateBom(id: number, idempotencyKey: string): Promise<BomRecord> {
  return request<BomRecord>(
    {
      url: `/mes/boms/${id}/activate`,
      method: 'POST',
      data: {},
    },
    idempotencyKey,
  )
}

export function obsoleteBom(id: number, idempotencyKey: string): Promise<BomRecord> {
  return request<BomRecord>(
    {
      url: `/mes/boms/${id}/obsolete`,
      method: 'POST',
      data: {},
    },
    idempotencyKey,
  )
}
