package com.motoerp.system.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.system.api.AuthDtos.IdsRequest;
import com.motoerp.system.api.AuthDtos.PermissionResponse;
import com.motoerp.system.api.AuthDtos.RoleRequest;
import com.motoerp.system.api.AuthDtos.RoleResponse;
import com.motoerp.system.service.PermissionService;
import com.motoerp.system.service.RoleAdminService;
import jakarta.validation.Valid;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

@RestController
@RequestMapping
@PreAuthorize("hasAuthority('system:role:read')")
public class RoleAdminController {

    private final RoleAdminService roles;
    private final PermissionService permissions;
    private final ApiResponses responses;

    public RoleAdminController(RoleAdminService roles, PermissionService permissions, ApiResponses responses) {
        this.roles = roles;
        this.permissions = permissions;
        this.responses = responses;
    }

    @GetMapping("/roles")
    public ResponseEntity<ApiResponse<List<RoleResponse>>> list() {
        return responses.ok(roles.list());
    }

    @PostMapping("/roles")
    @PreAuthorize("hasAuthority('system:role:write')")
    public ResponseEntity<ApiResponse<RoleResponse>> create(@Valid @RequestBody RoleRequest request) {
        return responses.created(roles.create(request));
    }

    @PutMapping("/roles/{id}")
    @PreAuthorize("hasAuthority('system:role:write')")
    public ResponseEntity<ApiResponse<RoleResponse>> update(@PathVariable long id,
                                                            @Valid @RequestBody RoleRequest request) {
        return responses.ok(roles.update(id, request));
    }

    @PutMapping("/roles/{id}/permissions")
    @PreAuthorize("hasAuthority('system:role:write')")
    public ResponseEntity<ApiResponse<RoleResponse>> assignPermissions(@PathVariable long id,
                                                                      @Valid @RequestBody IdsRequest request) {
        return responses.ok(roles.assignPermissions(id, request.ids()));
    }

    @GetMapping("/permissions/tree")
    public ResponseEntity<ApiResponse<List<PermissionResponse>>> permissionTree() {
        return responses.ok(permissions.tree());
    }
}
