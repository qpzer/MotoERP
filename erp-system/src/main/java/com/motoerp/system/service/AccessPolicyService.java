package com.motoerp.system.service;

import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.motoerp.system.api.AuthDtos.MenuResponse;
import com.motoerp.system.api.AuthDtos.ProfileResponse;
import com.motoerp.system.domain.SysPermission;
import com.motoerp.system.domain.SysRole;
import com.motoerp.system.domain.SysRolePermission;
import com.motoerp.system.domain.SysUser;
import com.motoerp.system.domain.SysUserRole;
import com.motoerp.system.mapper.SysPermissionMapper;
import com.motoerp.system.mapper.SysRoleMapper;
import com.motoerp.system.mapper.SysRolePermissionMapper;
import com.motoerp.system.mapper.SysUserRoleMapper;
import org.springframework.stereotype.Service;

import java.util.Comparator;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

@Service
public class AccessPolicyService {

    private final SysUserRoleMapper userRoleMapper;
    private final SysRoleMapper roleMapper;
    private final SysRolePermissionMapper rolePermissionMapper;
    private final SysPermissionMapper permissionMapper;

    public AccessPolicyService(SysUserRoleMapper userRoleMapper, SysRoleMapper roleMapper,
                               SysRolePermissionMapper rolePermissionMapper, SysPermissionMapper permissionMapper) {
        this.userRoleMapper = userRoleMapper;
        this.roleMapper = roleMapper;
        this.rolePermissionMapper = rolePermissionMapper;
        this.permissionMapper = permissionMapper;
    }

    public ProfileResponse profile(SysUser user) {
        List<SysRole> assigned = assignedRoles(user.getId());
        List<SysPermission> permissions = permissions(user.getId());
        Set<String> roleCodes = assigned.stream().filter(role -> "ACTIVE".equals(role.getStatus()))
                .map(SysRole::getCode).collect(LinkedHashSet::new, Set::add, Set::addAll);
        Set<String> authorities = permissions.stream().map(SysPermission::getCode)
                .collect(LinkedHashSet::new, Set::add, Set::addAll);
        return new ProfileResponse(user.getId(), user.getUsername(), user.getDisplayName(), roleCodes,
                authorities, menus(null, permissions));
    }

    public List<SysRole> assignedRoles(long userId) {
        List<Long> ids = userRoleMapper.selectList(Wrappers.<SysUserRole>lambdaQuery()
                        .eq(SysUserRole::getUserId, userId))
                .stream().map(SysUserRole::getRoleId).toList();
        return ids.isEmpty() ? List.of() : roleMapper.selectByIds(ids);
    }

    public List<SysPermission> permissions(long userId) {
        List<Long> roleIds = assignedRoles(userId).stream().filter(role -> "ACTIVE".equals(role.getStatus()))
                .map(SysRole::getId).toList();
        if (roleIds.isEmpty()) {
            return List.of();
        }
        List<Long> permissionIds = rolePermissionMapper.selectList(Wrappers.<SysRolePermission>lambdaQuery()
                        .in(SysRolePermission::getRoleId, roleIds))
                .stream().map(SysRolePermission::getPermissionId).distinct().toList();
        return permissionIds.isEmpty() ? List.of() : permissionMapper.selectByIds(permissionIds);
    }

    public List<MenuResponse> menus(Long rootId, List<SysPermission> permissions) {
        return permissions.stream()
                .filter(permission -> rootId == null ? permission.getParentId() == null
                        : rootId.equals(permission.getParentId()))
                .filter(permission -> !"ACTION".equals(permission.getType()))
                .sorted(Comparator.comparing(SysPermission::getSort).thenComparing(SysPermission::getId))
                .map(permission -> new MenuResponse(permission.getId(), permission.getCode(), permission.getName(),
                        permission.getType(), permission.getRoutePath(), permission.getSort(),
                        menus(permission.getId(), permissions)))
                .toList();
    }
}
