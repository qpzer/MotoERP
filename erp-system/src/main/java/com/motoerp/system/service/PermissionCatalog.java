package com.motoerp.system.service;

import java.util.List;
import java.util.Map;
import java.util.Set;

public final class PermissionCatalog {

    public record Seed(String code, String name, String type, String routePath, int sort, String parentCode) {
    }

    public static final List<Seed> PERMISSIONS = List.of(
            new Seed("workspace:menu", "工作台", "MENU", "/workspace", 0, null),
            new Seed("system:directory", "系统管理", "DIRECTORY", null, 90, null),
            new Seed("system:user:menu", "用户管理", "MENU", "/users", 91, "system:directory"),
            new Seed("system:user:read", "查看用户", "ACTION", null, 0, "system:user:menu"),
            new Seed("system:user:write", "维护用户", "ACTION", null, 0, "system:user:menu"),
            new Seed("system:role:menu", "角色权限", "MENU", "/roles", 92, "system:directory"),
            new Seed("system:role:read", "查看角色权限", "ACTION", null, 0, "system:role:menu"),
            new Seed("system:role:write", "维护角色权限", "ACTION", null, 0, "system:role:menu"),
            new Seed("crm:directory", "客户与销售", "DIRECTORY", null, 10, null),
            new Seed("crm:customer:menu", "客户管理", "MENU", "/customers", 11, "crm:directory"),
            new Seed("crm:customer:read", "查看客户", "ACTION", null, 0, "crm:customer:menu"),
            new Seed("crm:customer:write", "维护客户", "ACTION", null, 0, "crm:customer:menu"),
            new Seed("purchase:directory", "采购管理", "DIRECTORY", null, 20, null),
            new Seed("purchase:supplier:menu", "供应商管理", "MENU", "/suppliers", 21, "purchase:directory"),
            new Seed("purchase:supplier:read", "查看供应商", "ACTION", null, 0, "purchase:supplier:menu"),
            new Seed("purchase:supplier:write", "维护供应商", "ACTION", null, 0, "purchase:supplier:menu"),
            new Seed("inventory:directory", "库存管理", "DIRECTORY", null, 30, null),
            new Seed("inventory:item:menu", "产品资料", "MENU", "/items", 31, "inventory:directory"),
            new Seed("inventory:item:read", "查看产品", "ACTION", null, 0, "inventory:item:menu"),
            new Seed("inventory:item:write", "维护产品", "ACTION", null, 0, "inventory:item:menu"),
            new Seed("inventory:warehouse:menu", "仓库资料", "MENU", "/warehouses", 32, "inventory:directory"),
            new Seed("inventory:warehouse:read", "查看仓库", "ACTION", null, 0, "inventory:warehouse:menu"),
            new Seed("inventory:warehouse:write", "维护仓库", "ACTION", null, 0, "inventory:warehouse:menu"),
            new Seed("inventory:stock:read", "查看库存", "ACTION", null, 0, "inventory:directory"),
            new Seed("mes:directory", "轻量生产", "DIRECTORY", null, 40, null),
            new Seed("mes:bom:menu", "BOM 管理", "MENU", "/boms", 41, "mes:directory"),
            new Seed("mes:bom:read", "查看 BOM", "ACTION", null, 0, "mes:bom:menu"),
            new Seed("mes:bom:write", "维护 BOM", "ACTION", null, 0, "mes:bom:menu"),
            new Seed("finance:read", "查看财务", "ACTION", null, 0, null),
            new Seed("finance:write", "维护财务", "ACTION", null, 0, null)
    );

    public static final Map<String, Set<String>> ROLE_GRANTS = Map.of(
            "SALES", Set.of("workspace:menu", "crm:directory", "crm:customer:menu", "crm:customer:read",
                    "crm:customer:write", "inventory:item:read", "inventory:warehouse:read", "inventory:stock:read"),
            "PURCHASE", Set.of("workspace:menu", "purchase:directory", "purchase:supplier:menu",
                    "purchase:supplier:read", "purchase:supplier:write", "inventory:item:read",
                    "inventory:warehouse:read", "inventory:stock:read"),
            "WAREHOUSE", Set.of("workspace:menu", "inventory:directory", "inventory:item:menu",
                    "inventory:item:read", "inventory:item:write", "inventory:warehouse:menu",
                    "inventory:warehouse:read", "inventory:warehouse:write", "inventory:stock:read"),
            "PRODUCTION", Set.of("workspace:menu", "mes:directory", "mes:bom:menu", "mes:bom:read",
                    "mes:bom:write", "inventory:item:read", "inventory:warehouse:read", "inventory:stock:read"),
            "FINANCE", Set.of("workspace:menu", "finance:read", "finance:write")
    );

    private PermissionCatalog() {
    }
}
