package com.motoerp.system.service;

import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.motoerp.system.domain.SysPermission;
import com.motoerp.system.domain.SysRole;
import com.motoerp.system.domain.SysRolePermission;
import com.motoerp.system.domain.SysUser;
import com.motoerp.system.domain.SysUserRole;
import com.motoerp.system.mapper.SysPermissionMapper;
import com.motoerp.system.mapper.SysRoleMapper;
import com.motoerp.system.mapper.SysRolePermissionMapper;
import com.motoerp.system.mapper.SysUserMapper;
import com.motoerp.system.mapper.SysUserRoleMapper;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.ApplicationArguments;
import org.springframework.boot.ApplicationRunner;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.core.env.Environment;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;

import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;

@Component
@ConditionalOnProperty(name = "erp.demo.enabled", havingValue = "true", matchIfMissing = true)
public class DemoAccountInitializer implements ApplicationRunner {

    private static final Logger log = LoggerFactory.getLogger(DemoAccountInitializer.class);

    private final SysPermissionMapper permissions;
    private final SysRoleMapper roles;
    private final SysUserMapper users;
    private final SysRolePermissionMapper rolePermissions;
    private final SysUserRoleMapper userRoles;
    private final PasswordEncoder encoder;
    private final Environment environment;

    public DemoAccountInitializer(SysPermissionMapper permissions, SysRoleMapper roles, SysUserMapper users,
                                  SysRolePermissionMapper rolePermissions, SysUserRoleMapper userRoles,
                                  PasswordEncoder encoder, Environment environment) {
        this.permissions = permissions;
        this.roles = roles;
        this.users = users;
        this.rolePermissions = rolePermissions;
        this.userRoles = userRoles;
        this.encoder = encoder;
        this.environment = environment;
    }

    @Override
    @Transactional
    public void run(ApplicationArguments args) {
        Map<String, String> accounts = new LinkedHashMap<>();
        accounts.put("admin", "ADMIN");
        accounts.put("sales", "SALES");
        accounts.put("purchase", "PURCHASE");
        accounts.put("warehouse", "WAREHOUSE");
        accounts.put("production", "PRODUCTION");
        accounts.put("finance", "FINANCE");
        Map<String, String> passwords = new HashMap<>();
        accounts.forEach((username, role) -> {
            String password = environment.getProperty("ERP_DEMO_" + username.toUpperCase() + "_PASSWORD");
            if (password == null || password.length() < 8 || password.length() > 72 || password.startsWith("replace-with")) {
                throw new IllegalStateException("ERP_DEMO_" + username.toUpperCase()
                        + "_PASSWORD must be a local 8-72 character non-placeholder password");
            }
            passwords.put(username, password);
        });

        Map<String, Long> permissionIds = new HashMap<>();
        Set<String> insertedPermissions = new HashSet<>();
        for (PermissionCatalog.Seed seed : PermissionCatalog.PERMISSIONS) {
            SysPermission permission = permissions.selectOne(Wrappers.<SysPermission>lambdaQuery()
                    .eq(SysPermission::getCode, seed.code()));
            if (permission == null) {
                permission = new SysPermission();
                permission.setCode(seed.code());
                permission.setName(seed.name());
                permission.setType(seed.type());
                permission.setRoutePath(seed.routePath());
                permission.setSort(seed.sort());
                permission.setParentId(seed.parentCode() == null ? null : permissionIds.get(seed.parentCode()));
                permissions.insert(permission);
                insertedPermissions.add(seed.code());
            } else {
                Long parentId = seed.parentCode() == null ? null : permissionIds.get(seed.parentCode());
                if (!java.util.Objects.equals(permission.getParentId(), parentId)) {
                    permission.setParentId(parentId);
                    permissions.updateById(permission);
                }
            }
            permissionIds.put(permission.getCode(), permission.getId());
        }

        Map<String, Long> roleIds = new HashMap<>();
        accounts.forEach((username, roleCode) -> {
            SysRole role = roles.selectOne(Wrappers.<SysRole>lambdaQuery().eq(SysRole::getCode, roleCode));
            boolean createdRole = role == null;
            if (createdRole) {
                role = new SysRole();
                role.setCode(roleCode);
                role.setName(roleName(roleCode));
                role.setStatus("ACTIVE");
                role.setVersion(0);
                roles.insert(role);
            }
            roleIds.put(roleCode, role.getId());
            long roleId = role.getId();
            Set<String> grantedCodes = PermissionCatalog.ROLE_GRANTS.getOrDefault(roleCode, Set.of());
            PermissionCatalog.PERMISSIONS.stream()
                    .filter(seed -> roleCode.equals("ADMIN") || grantedCodes.contains(seed.code()))
                    .filter(seed -> createdRole || insertedPermissions.contains(seed.code()))
                    .forEach(seed -> ensureRolePermission(roleId, permissionIds.get(seed.code())));
        });

        accounts.forEach((username, roleCode) -> {
            SysUser user = users.selectOne(Wrappers.<SysUser>lambdaQuery().eq(SysUser::getUsername, username));
            if (user == null) {
                user = new SysUser();
                user.setUsername(username);
                user.setDisplayName(displayName(username));
                user.setPasswordHash(encoder.encode(passwords.get(username)));
                user.setStatus("ACTIVE");
                user.setVersion(0);
                users.insert(user);
            }
            ensureUserRole(user.getId(), roleIds.get(roleCode));
        });
        log.info("demo RBAC initialization completed: users=6 roles=6 permissions={}", PermissionCatalog.PERMISSIONS.size());
    }

    private void ensureRolePermission(long roleId, long permissionId) {
        if (rolePermissions.selectCount(Wrappers.<SysRolePermission>lambdaQuery()
                .eq(SysRolePermission::getRoleId, roleId)
                .eq(SysRolePermission::getPermissionId, permissionId)) == 0) {
            SysRolePermission relation = new SysRolePermission();
            relation.setRoleId(roleId);
            relation.setPermissionId(permissionId);
            rolePermissions.insert(relation);
        }
    }

    private void ensureUserRole(long userId, long roleId) {
        if (userRoles.selectCount(Wrappers.<SysUserRole>lambdaQuery()
                .eq(SysUserRole::getUserId, userId).eq(SysUserRole::getRoleId, roleId)) == 0) {
            SysUserRole relation = new SysUserRole();
            relation.setUserId(userId);
            relation.setRoleId(roleId);
            userRoles.insert(relation);
        }
    }

    private String roleName(String code) {
        return switch (code) {
            case "ADMIN" -> "系统管理员";
            case "SALES" -> "销售人员";
            case "PURCHASE" -> "采购人员";
            case "WAREHOUSE" -> "仓库人员";
            case "PRODUCTION" -> "生产人员";
            case "FINANCE" -> "财务人员";
            default -> throw new IllegalArgumentException("unknown demo role");
        };
    }

    private String displayName(String username) {
        return switch (username) {
            case "admin" -> "系统管理员";
            case "sales" -> "销售演示员";
            case "purchase" -> "采购演示员";
            case "warehouse" -> "仓库演示员";
            case "production" -> "生产演示员";
            case "finance" -> "财务演示员";
            default -> throw new IllegalArgumentException("unknown demo user");
        };
    }
}
