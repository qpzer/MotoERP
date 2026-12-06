package com.motoerp.system.service;

import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.motoerp.common.api.BusinessException;
import com.motoerp.system.api.AuthDtos.RoleRequest;
import com.motoerp.system.api.AuthDtos.RoleResponse;
import com.motoerp.system.domain.SysPermission;
import com.motoerp.system.domain.SysRole;
import com.motoerp.system.domain.SysRolePermission;
import com.motoerp.system.mapper.SysPermissionMapper;
import com.motoerp.system.mapper.SysRoleMapper;
import com.motoerp.system.mapper.SysRolePermissionMapper;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;
import java.util.Locale;

@Service
public class RoleAdminService {

    private final SysRoleMapper roles;
    private final SysPermissionMapper permissions;
    private final SysRolePermissionMapper rolePermissions;

    public RoleAdminService(SysRoleMapper roles, SysPermissionMapper permissions,
                            SysRolePermissionMapper rolePermissions) {
        this.roles = roles;
        this.permissions = permissions;
        this.rolePermissions = rolePermissions;
    }

    public List<RoleResponse> list() {
        return roles.selectList(Wrappers.<SysRole>lambdaQuery().orderByAsc(SysRole::getId))
                .stream().map(this::response).toList();
    }

    @Transactional
    public RoleResponse create(RoleRequest request) {
        validate(request);
        SysRole role = new SysRole();
        role.setCode(request.code().trim().toUpperCase(Locale.ROOT));
        role.setName(request.name().trim());
        role.setStatus(request.status());
        role.setVersion(0);
        roles.insert(role);
        if (request.permissionIds() != null) {
            replacePermissions(role.getId(), request.permissionIds());
        }
        return response(roles.selectById(role.getId()));
    }

    @Transactional
    public RoleResponse update(long id, RoleRequest request) {
        if (request.version() == null) {
            throw BusinessException.badRequest("version 不能为空");
        }
        validate(request);
        SysRole role = get(id);
        role.setVersion(request.version());
        role.setName(request.name().trim());
        role.setStatus(request.status());
        role.setCreatedAt(null);
        role.setUpdatedAt(null);
        if (roles.updateById(role) != 1) {
            throw BusinessException.conflict("角色已被其他请求修改，请刷新后重试");
        }
        if (request.permissionIds() != null) {
            replacePermissions(id, request.permissionIds());
        }
        return response(roles.selectById(id));
    }

    @Transactional
    public RoleResponse assignPermissions(long id, List<Long> permissionIds) {
        get(id);
        replacePermissions(id, permissionIds);
        return response(roles.selectById(id));
    }

    private void replacePermissions(long roleId, List<Long> permissionIds) {
        List<Long> ids = permissionIds == null ? List.of() : permissionIds.stream().distinct().toList();
        if (!ids.isEmpty()) {
            List<SysPermission> selected = permissions.selectByIds(ids);
            if (selected.size() != ids.size()) {
                throw BusinessException.badRequest("存在无效的权限 ID");
            }
        }
        rolePermissions.delete(Wrappers.<SysRolePermission>lambdaQuery().eq(SysRolePermission::getRoleId, roleId));
        for (Long permissionId : ids) {
            SysRolePermission relation = new SysRolePermission();
            relation.setRoleId(roleId);
            relation.setPermissionId(permissionId);
            rolePermissions.insert(relation);
        }
    }

    private SysRole get(long id) {
        SysRole role = roles.selectById(id);
        if (role == null) {
            throw BusinessException.notFound("角色不存在");
        }
        return role;
    }

    private RoleResponse response(SysRole role) {
        List<Long> ids = rolePermissions.selectList(Wrappers.<SysRolePermission>lambdaQuery()
                        .eq(SysRolePermission::getRoleId, role.getId()))
                .stream().map(SysRolePermission::getPermissionId).toList();
        return new RoleResponse(role.getId(), role.getCode(), role.getName(), role.getStatus(), role.getVersion(),
                ids, role.getCreatedAt(), role.getUpdatedAt());
    }

    private void validate(RoleRequest request) {
        if (!List.of("ACTIVE", "DISABLED").contains(request.status())) {
            throw BusinessException.badRequest("角色状态只能是 ACTIVE 或 DISABLED");
        }
        if (!request.code().trim().toUpperCase(Locale.ROOT).matches("[A-Z][A-Z0-9_]{1,63}")) {
            throw BusinessException.badRequest("角色编码须以字母开头，只能包含大写字母、数字和下划线");
        }
    }
}
