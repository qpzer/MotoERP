package com.motoerp.system.service;

import com.motoerp.system.api.AuthDtos.PermissionResponse;
import com.motoerp.system.domain.SysPermission;
import com.motoerp.system.mapper.SysPermissionMapper;
import org.springframework.stereotype.Service;

import java.util.Comparator;
import java.util.List;

@Service
public class PermissionService {

    private final SysPermissionMapper mapper;

    public PermissionService(SysPermissionMapper mapper) {
        this.mapper = mapper;
    }

    public List<PermissionResponse> tree() {
        return children(null, mapper.selectList(null));
    }

    private List<PermissionResponse> children(Long parentId, List<SysPermission> permissions) {
        return permissions.stream()
                .filter(permission -> parentId == null ? permission.getParentId() == null
                        : parentId.equals(permission.getParentId()))
                .sorted(Comparator.comparing(SysPermission::getSort).thenComparing(SysPermission::getId))
                .map(permission -> new PermissionResponse(permission.getId(), permission.getParentId(),
                        permission.getCode(), permission.getName(), permission.getType(), permission.getRoutePath(),
                        permission.getSort(), children(permission.getId(), permissions)))
                .toList();
    }
}
