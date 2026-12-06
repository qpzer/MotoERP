import { request } from './http'
import type { CurrentUser, LoginResponse } from './types'

export interface LoginPayload {
  username: string
  password: string
}

export function login(payload: LoginPayload): Promise<LoginResponse> {
  return request<LoginResponse>({
    url: '/auth/login',
    method: 'POST',
    data: payload,
  })
}

export function fetchCurrentUser(): Promise<CurrentUser> {
  return request<CurrentUser>({
    url: '/auth/me',
    method: 'GET',
  })
}

export function logout(): Promise<void> {
  return request<void>({
    url: '/auth/logout',
    method: 'POST',
  })
}
