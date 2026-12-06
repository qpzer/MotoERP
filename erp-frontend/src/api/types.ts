export interface ApiEnvelope<T> {
  code: string
  message: string
  data: T
  traceId?: string | null
}

export interface ApiFieldError {
  field: string
  message: string
}

export interface ApiErrorBody {
  code?: string
  message?: string
  data?: unknown
  traceId?: string | null
  fieldErrors?: ApiFieldError[]
}

export interface PageResult<T> {
  content: T[]
  page: number
  size: number
  total: number
  totalPages: number
}

export interface PageQuery {
  page: number
  size: number
  keyword?: string
  status?: string
  sort?: string
}

export type MenuType = 'DIRECTORY' | 'MENU'

export interface MenuNode {
  id: number
  code: string
  name: string
  type: MenuType
  routePath: string | null
  sort: number
  children: MenuNode[]
}

export interface CurrentUser {
  id: number
  username: string
  displayName: string
  roles: string[]
  authorities: string[]
  menus: MenuNode[]
}

export interface LoginResponse {
  accessToken: string
  tokenType: string
  expiresIn: number
  expiresAt: string
  user: CurrentUser
}

export interface MasterRecord {
  id: number
  code: string
  name: string
  status: string
  version: number
  createdAt?: string
  updatedAt?: string
  [key: string]: unknown
}
