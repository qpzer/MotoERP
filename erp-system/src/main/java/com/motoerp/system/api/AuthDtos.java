package com.motoerp.system.api;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

import java.time.Instant;
import java.time.LocalDateTime;
import java.util.List;
import java.util.Set;

public final class AuthDtos {

    private AuthDtos() {
    }

    public record LoginRequest(@NotBlank @Size(max = 64) String username,
                               @NotBlank @Size(max = 72) String password) {
    }

    public record MenuResponse(Long id, String code, String name, String type, String routePath,
                               Integer sort, List<MenuResponse> children) {
    }

    public record ProfileResponse(Long id, String username, String displayName, Set<String> roles,
                                  Set<String> authorities, List<MenuResponse> menus) {
    }

    public record LoginResponse(String accessToken, String tokenType, long expiresIn,
                                Instant expiresAt, ProfileResponse user) {
    }

    public record UserResponse(Long id, String username, String displayName, String status,
                               Integer version, List<Long> roleIds, Set<String> roles,
                               LocalDateTime createdAt, LocalDateTime updatedAt) {
    }

    public record CreateUserRequest(@NotBlank @Size(max = 64) String username,
                                    @NotBlank @Size(max = 100) String displayName,
                                    @NotBlank @Size(min = 8, max = 72) String password,
                                    @NotBlank String status, List<Long> roleIds) {
    }

    public record UpdateUserRequest(Integer version, @NotBlank @Size(max = 100) String displayName,
                                    @Size(min = 8, max = 72) String password, @NotBlank String status,
                                    List<Long> roleIds) {
    }

    public record RoleResponse(Long id, String code, String name, String status, Integer version,
                               List<Long> permissionIds, LocalDateTime createdAt, LocalDateTime updatedAt) {
    }

    public record RoleRequest(@NotBlank @Size(max = 64) String code, @NotBlank @Size(max = 100) String name,
                              @NotBlank String status, Integer version, List<Long> permissionIds) {
    }

    public record IdsRequest(List<Long> ids) {
    }

    public record PermissionResponse(Long id, Long parentId, String code, String name, String type,
                                     String routePath, Integer sort, List<PermissionResponse> children) {
    }
}
