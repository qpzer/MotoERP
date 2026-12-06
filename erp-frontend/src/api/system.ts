import { request } from './http'
import { pageParams } from './params'
import type { PageQuery, PageResult } from './types'

export interface UserRow {
  id: number
  username: string
  displayName: string
  status: string
  version: number
  roleIds: number[]
  roles: string[]
  createdAt?: string
  updatedAt?: string
}

export interface RoleRow {
  id: number
  code: string
  name: string
  status: string
  version: number
  permissionIds: number[]
  createdAt?: string
  updatedAt?: string
}

export interface PermissionNode {
  id: number
  parentId: number | null
  code: string
  name: string
  type: string
  routePath: string | null
  sort: number
  children: PermissionNode[]
}

export interface CreateUserPayload {
  username: string
  displayName: string
  password: string
  status: string
  roleIds: number[]
}

export interface UpdateUserPayload {
  version: number
  displayName: string
  password?: string
  status: string
  roleIds: number[]
}

export interface RolePayload {
  code: string
  name: string
  status: string
  version?: number
  permissionIds: number[]
}

export function listUsers(query: PageQuery): Promise<PageResult<UserRow>> {
  return request<PageResult<UserRow>>({
    url: '/system/users',
    method: 'GET',
    params: pageParams(query),
  })
}

export function createUser(payload: CreateUserPayload, idempotencyKey: string): Promise<UserRow> {
  return request<UserRow>(
    {
      url: '/system/users',
      method: 'POST',
      data: payload,
    },
    idempotencyKey,
  )
}

export function updateUser(
  id: number,
  payload: UpdateUserPayload,
  idempotencyKey: string,
): Promise<UserRow> {
  return request<UserRow>(
    {
      url: `/system/users/${id}`,
      method: 'PUT',
      data: payload,
    },
    idempotencyKey,
  )
}

export function assignUserRoles(
  id: number,
  ids: number[],
  idempotencyKey: string,
): Promise<UserRow> {
  return request<UserRow>(
    {
      url: `/system/users/${id}/roles`,
      method: 'PUT',
      data: { ids },
    },
    idempotencyKey,
  )
}

export function listRoles(): Promise<RoleRow[]> {
  return request<RoleRow[]>({
    url: '/system/roles',
    method: 'GET',
  })
}

export function createRole(payload: RolePayload, idempotencyKey: string): Promise<RoleRow> {
  return request<RoleRow>(
    {
      url: '/system/roles',
      method: 'POST',
      data: payload,
    },
    idempotencyKey,
  )
}

export function updateRole(
  id: number,
  payload: RolePayload,
  idempotencyKey: string,
): Promise<RoleRow> {
  return request<RoleRow>(
    {
      url: `/system/roles/${id}`,
      method: 'PUT',
      data: payload,
    },
    idempotencyKey,
  )
}

export function assignRolePermissions(
  id: number,
  ids: number[],
  idempotencyKey: string,
): Promise<RoleRow> {
  return request<RoleRow>(
    {
      url: `/system/roles/${id}/permissions`,
      method: 'PUT',
      data: { ids },
    },
    idempotencyKey,
  )
}

export function fetchPermissionTree(): Promise<PermissionNode[]> {
  return request<PermissionNode[]>({
    url: '/system/permissions/tree',
    method: 'GET',
  })
}
