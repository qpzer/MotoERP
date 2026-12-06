package com.motoerp.system.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.motoerp.common.api.BusinessException;
import com.motoerp.common.api.PageResult;
import com.motoerp.system.api.AuthDtos.CreateUserRequest;
import com.motoerp.system.api.AuthDtos.UpdateUserRequest;
import com.motoerp.system.api.AuthDtos.UserResponse;
import com.motoerp.system.domain.SysRole;
import com.motoerp.system.domain.SysUser;
import com.motoerp.system.domain.SysUserRole;
import com.motoerp.system.mapper.SysRoleMapper;
import com.motoerp.system.mapper.SysUserMapper;
import com.motoerp.system.mapper.SysUserRoleMapper;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;
import java.util.Locale;

@Service
public class UserAdminService {

    private final SysUserMapper users;
    private final SysRoleMapper roles;
    private final SysUserRoleMapper userRoles;
    private final PasswordEncoder encoder;
    private final AccessPolicyService accessPolicy;

    public UserAdminService(SysUserMapper users, SysRoleMapper roles, SysUserRoleMapper userRoles,
                            PasswordEncoder encoder, AccessPolicyService accessPolicy) {
        this.users = users;
        this.roles = roles;
        this.userRoles = userRoles;
        this.encoder = encoder;
        this.accessPolicy = accessPolicy;
    }

    public PageResult<UserResponse> list(int page, int size, String keyword, String sort) {
        LambdaQueryWrapper<SysUser> query = Wrappers.<SysUser>lambdaQuery();
        if (keyword != null && !keyword.isBlank()) {
            String value = "%" + keyword.trim() + "%";
            query.and(wrapper -> wrapper.like(SysUser::getUsername, value).or().like(SysUser::getDisplayName, value));
        }
        String sortKey = sort.toLowerCase(Locale.ROOT);
        boolean ascending = sortKey.endsWith(",asc");
        if (sortKey.startsWith("username,")) {
            query.orderBy(true, ascending, SysUser::getUsername);
        } else {
            query.orderBy(true, ascending, SysUser::getCreatedAt);
        }
        Page<SysUser> result = users.selectPage(new Page<>(page, size), query);
        return PageResult.of(result.getRecords().stream().map(this::response).toList(), page, size, result.getTotal());
    }

    @Transactional
    public UserResponse create(CreateUserRequest request) {
        validateStatus(request.status());
        SysUser user = new SysUser();
        user.setUsername(request.username().trim().toLowerCase(Locale.ROOT));
        user.setDisplayName(request.displayName().trim());
        user.setPasswordHash(encoder.encode(request.password()));
        user.setStatus(request.status());
        user.setVersion(0);
        users.insert(user);
        replaceRoles(user.getId(), request.roleIds());
        return response(users.selectById(user.getId()));
    }

    @Transactional
    public UserResponse update(long id, UpdateUserRequest request) {
        if (request.version() == null) {
            throw BusinessException.badRequest("version 不能为空");
        }
        validateStatus(request.status());
        SysUser user = get(id);
        user.setVersion(request.version());
        user.setDisplayName(request.displayName().trim());
        user.setStatus(request.status());
        if (request.password() != null && !request.password().isBlank()) {
            user.setPasswordHash(encoder.encode(request.password()));
        }
        user.setCreatedAt(null);
        user.setUpdatedAt(null);
        if (users.updateById(user) != 1) {
            throw BusinessException.conflict("用户已被其他请求修改，请刷新后重试");
        }
        if (request.roleIds() != null) {
            replaceRoles(id, request.roleIds());
        }
        return response(users.selectById(id));
    }

    @Transactional
    public UserResponse assignRoles(long id, List<Long> roleIds) {
        get(id);
        replaceRoles(id, roleIds);
        return response(users.selectById(id));
    }

    private SysUser get(long id) {
        SysUser user = users.selectById(id);
        if (user == null) {
            throw BusinessException.notFound("用户不存在");
        }
        return user;
    }

    private void replaceRoles(long userId, List<Long> roleIds) {
        if (roleIds == null || roleIds.isEmpty()) {
            throw BusinessException.badRequest("用户至少需要一个角色");
        }
        List<Long> ids = roleIds.stream().distinct().toList();
        List<SysRole> selected = roles.selectByIds(ids);
        if (selected.size() != ids.size() || selected.stream().anyMatch(role -> !"ACTIVE".equals(role.getStatus()))) {
            throw BusinessException.badRequest("角色不存在或已停用");
        }
        userRoles.delete(Wrappers.<SysUserRole>lambdaQuery().eq(SysUserRole::getUserId, userId));
        for (Long roleId : ids) {
            SysUserRole relation = new SysUserRole();
            relation.setUserId(userId);
            relation.setRoleId(roleId);
            userRoles.insert(relation);
        }
    }

    private UserResponse response(SysUser user) {
        var assigned = accessPolicy.assignedRoles(user.getId());
        return new UserResponse(user.getId(), user.getUsername(), user.getDisplayName(), user.getStatus(),
                user.getVersion(), assigned.stream().map(SysRole::getId).toList(),
                assigned.stream().map(SysRole::getCode).collect(java.util.stream.Collectors.toSet()),
                user.getCreatedAt(), user.getUpdatedAt());
    }

    private void validateStatus(String status) {
        if (!List.of("ACTIVE", "DISABLED").contains(status)) {
            throw BusinessException.badRequest("用户状态只能是 ACTIVE 或 DISABLED");
        }
    }
}
