package com.motoerp.system.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.PageResult;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.system.api.AuthDtos.CreateUserRequest;
import com.motoerp.system.api.AuthDtos.IdsRequest;
import com.motoerp.system.api.AuthDtos.UpdateUserRequest;
import com.motoerp.system.api.AuthDtos.UserResponse;
import com.motoerp.system.service.UserAdminService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.Pattern;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@Validated
@RestController
@RequestMapping("/users")
@PreAuthorize("hasAuthority('system:user:read')")
public class UserAdminController {

    private final UserAdminService users;
    private final ApiResponses responses;

    public UserAdminController(UserAdminService users, ApiResponses responses) {
        this.users = users;
        this.responses = responses;
    }

    @GetMapping
    public ResponseEntity<ApiResponse<PageResult<UserResponse>>> list(
            @RequestParam(defaultValue = "1") @Min(1) int page,
            @RequestParam(defaultValue = "20") @Min(1) @Max(100) int size,
            @RequestParam(required = false) String keyword,
            @RequestParam(defaultValue = "createdAt,desc")
            @Pattern(regexp = "(?i)(createdAt|username),(asc|desc)") String sort) {
        return responses.ok(users.list(page, size, keyword, sort));
    }

    @PostMapping
    @PreAuthorize("hasAuthority('system:user:write')")
    public ResponseEntity<ApiResponse<UserResponse>> create(@Valid @RequestBody CreateUserRequest request) {
        return responses.created(users.create(request));
    }

    @PutMapping("/{id}")
    @PreAuthorize("hasAuthority('system:user:write')")
    public ResponseEntity<ApiResponse<UserResponse>> update(@PathVariable long id,
                                                            @Valid @RequestBody UpdateUserRequest request) {
        return responses.ok(users.update(id, request));
    }

    @PutMapping("/{id}/roles")
    @PreAuthorize("hasAuthority('system:user:write')")
    public ResponseEntity<ApiResponse<UserResponse>> assignRoles(@PathVariable long id,
                                                                 @Valid @RequestBody IdsRequest request) {
        return responses.ok(users.assignRoles(id, request.ids()));
    }
}
