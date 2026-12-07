import { request } from './http'
import { compactParams } from './params'
import { asList, asPage } from './response'
import type { PageResult } from './types'
import type { OrderLinePayload, SalesOrderRecord } from './sales'

export interface ContactRecord {
  id: number
  customerId: number
  name: string
  phone?: string | null
  email?: string | null
  position?: string | null
  isPrimary: boolean
  createdAt?: string
  updatedAt?: string
}

export interface ContactCreatePayload {
  name: string
  phone?: string | null
  email?: string | null
  position?: string | null
  isPrimary: boolean
}

export function listContacts(customerId: number): Promise<ContactRecord[]> {
  return request<ContactRecord[] | PageResult<ContactRecord>>({
    url: `/crm/customers/${customerId}/contacts`,
    method: 'GET',
  }).then((data) => asList(data))
}

export function createContact(
  customerId: number,
  payload: ContactCreatePayload,
  idempotencyKey: string,
): Promise<ContactRecord> {
  return request<ContactRecord>(
    {
      url: `/crm/customers/${customerId}/contacts`,
      method: 'POST',
      data: payload,
    },
    idempotencyKey,
  )
}

export interface OpportunityRecord {
  id: number
  code: string
  name: string
  customerId: number
  customerCode?: string | null
  customerName?: string | null
  expectedAmount: number
  status: string
  ownerId: number
  version: number
  createdAt?: string
  updatedAt?: string
}

export interface OpportunityQuery {
  page: number
  size: number
  keyword?: string
  status?: string
  customerId?: number | null
  sort?: string
}

export interface OpportunityPayload {
  code: string
  name: string
  customerId: number
  expectedAmount: number
  version?: number
}

export interface OpportunityConvertPayload {
  warehouseId: number
  version: number
  lines: OrderLinePayload[]
}

export function listOpportunities(
  query: OpportunityQuery,
): Promise<PageResult<OpportunityRecord>> {
  return request<PageResult<OpportunityRecord> | OpportunityRecord[]>({
    url: '/crm/opportunities',
    method: 'GET',
    params: compactParams({
      page: query.page,
      size: query.size,
      keyword: query.keyword,
      status: query.status,
      customerId: query.customerId,
      sort: query.sort,
    }),
  }).then((data) => asPage(data, query.page, query.size))
}

export function getOpportunity(id: number): Promise<OpportunityRecord> {
  return request<OpportunityRecord>({
    url: `/crm/opportunities/${id}`,
    method: 'GET',
  })
}

export function createOpportunity(
  payload: OpportunityPayload,
  idempotencyKey: string,
): Promise<OpportunityRecord> {
  return request<OpportunityRecord>(
    {
      url: '/crm/opportunities',
      method: 'POST',
      data: payload,
    },
    idempotencyKey,
  )
}

export function updateOpportunity(
  id: number,
  payload: OpportunityPayload,
  idempotencyKey: string,
): Promise<OpportunityRecord> {
  return request<OpportunityRecord>(
    {
      url: `/crm/opportunities/${id}`,
      method: 'PUT',
      data: payload,
    },
    idempotencyKey,
  )
}

export function winOpportunity(
  id: number,
  idempotencyKey: string,
): Promise<OpportunityRecord> {
  return request<OpportunityRecord>(
    {
      url: `/crm/opportunities/${id}/win`,
      method: 'POST',
      data: {},
    },
    idempotencyKey,
  )
}

export function loseOpportunity(
  id: number,
  idempotencyKey: string,
): Promise<OpportunityRecord> {
  return request<OpportunityRecord>(
    {
      url: `/crm/opportunities/${id}/lose`,
      method: 'POST',
      data: {},
    },
    idempotencyKey,
  )
}

export function convertOpportunity(
  id: number,
  payload: OpportunityConvertPayload,
  idempotencyKey: string,
): Promise<SalesOrderRecord> {
  return request<SalesOrderRecord>(
    {
      url: `/crm/opportunities/${id}/convert`,
      method: 'POST',
      data: payload,
    },
    idempotencyKey,
  )
}

export interface FollowUpRecord {
  id: number
  customerId: number
  customerCode?: string | null
  customerName?: string | null
  opportunityId?: number | null
  opportunityCode?: string | null
  opportunityName?: string | null
  content: string
  followedAt: string
  createdBy?: number
  createdAt?: string
  updatedAt?: string
}

export interface FollowUpQuery {
  page: number
  size: number
  customerId?: number | null
  opportunityId?: number | null
  sort?: string
}

export interface FollowUpCreatePayload {
  customerId: number
  opportunityId?: number | null
  content: string
  followedAt: string
}

export function listFollowUps(
  query: FollowUpQuery,
): Promise<PageResult<FollowUpRecord>> {
  return request<PageResult<FollowUpRecord> | FollowUpRecord[]>({
    url: '/crm/follow-ups',
    method: 'GET',
    params: compactParams({
      page: query.page,
      size: query.size,
      customerId: query.customerId,
      opportunityId: query.opportunityId,
      sort: query.sort,
    }),
  }).then((data) => asPage(data, query.page, query.size))
}

export function createFollowUp(
  payload: FollowUpCreatePayload,
  idempotencyKey: string,
): Promise<FollowUpRecord> {
  return request<FollowUpRecord>(
    {
      url: '/crm/follow-ups',
      method: 'POST',
      data: {
        customerId: payload.customerId,
        opportunityId: payload.opportunityId ?? undefined,
        content: payload.content,
        followedAt: payload.followedAt,
      },
    },
    idempotencyKey,
  )
}
