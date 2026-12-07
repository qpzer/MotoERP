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
            new Seed("crm:contact:menu", "联系人", "MENU", "/contacts", 12, "crm:directory"),
            new Seed("crm:contact:read", "查看联系人", "ACTION", null, 0, "crm:contact:menu"),
            new Seed("crm:contact:write", "维护联系人", "ACTION", null, 0, "crm:contact:menu"),
            new Seed("crm:opportunity:menu", "商机管理", "MENU", "/opportunities", 13, "crm:directory"),
            new Seed("crm:opportunity:read", "查看商机", "ACTION", null, 0, "crm:opportunity:menu"),
            new Seed("crm:opportunity:write", "维护商机", "ACTION", null, 0, "crm:opportunity:menu"),
            new Seed("crm:follow-up:menu", "跟进记录", "MENU", "/follow-ups", 14, "crm:directory"),
            new Seed("crm:follow-up:read", "查看跟进", "ACTION", null, 0, "crm:follow-up:menu"),
            new Seed("crm:follow-up:write", "新增跟进", "ACTION", null, 0, "crm:follow-up:menu"),
            new Seed("sales:order:menu", "销售订单", "MENU", "/sales-orders", 15, "crm:directory"),
            new Seed("sales:order:read", "查看销售订单", "ACTION", null, 0, "sales:order:menu"),
            new Seed("sales:order:write", "维护销售订单", "ACTION", null, 0, "sales:order:menu"),
            new Seed("sales:shipment:write", "创建销售发货", "ACTION", null, 0, "sales:order:menu"),
            new Seed("purchase:directory", "采购管理", "DIRECTORY", null, 20, null),
            new Seed("purchase:supplier:menu", "供应商管理", "MENU", "/suppliers", 21, "purchase:directory"),
            new Seed("purchase:supplier:read", "查看供应商", "ACTION", null, 0, "purchase:supplier:menu"),
            new Seed("purchase:supplier:write", "维护供应商", "ACTION", null, 0, "purchase:supplier:menu"),
            new Seed("purchase:order:menu", "采购订单", "MENU", "/purchase-orders", 22, "purchase:directory"),
            new Seed("purchase:order:read", "查看采购订单", "ACTION", null, 0, "purchase:order:menu"),
            new Seed("purchase:order:write", "维护采购订单", "ACTION", null, 0, "purchase:order:menu"),
            new Seed("purchase:receipt:write", "创建采购收货", "ACTION", null, 0, "purchase:order:menu"),
            new Seed("inventory:directory", "库存管理", "DIRECTORY", null, 30, null),
            new Seed("inventory:item:menu", "产品资料", "MENU", "/items", 31, "inventory:directory"),
            new Seed("inventory:item:read", "查看产品", "ACTION", null, 0, "inventory:item:menu"),
            new Seed("inventory:item:write", "维护产品", "ACTION", null, 0, "inventory:item:menu"),
            new Seed("inventory:warehouse:menu", "仓库资料", "MENU", "/warehouses", 32, "inventory:directory"),
            new Seed("inventory:warehouse:read", "查看仓库", "ACTION", null, 0, "inventory:warehouse:menu"),
            new Seed("inventory:warehouse:write", "维护仓库", "ACTION", null, 0, "inventory:warehouse:menu"),
            new Seed("inventory:stock:menu", "库存查询", "MENU", "/stocks", 33, "inventory:directory"),
            new Seed("inventory:stock:read", "查看库存", "ACTION", null, 0, "inventory:stock:menu"),
            new Seed("mes:directory", "轻量生产", "DIRECTORY", null, 40, null),
            new Seed("mes:bom:menu", "BOM 管理", "MENU", "/boms", 41, "mes:directory"),
            new Seed("mes:bom:read", "查看 BOM", "ACTION", null, 0, "mes:bom:menu"),
            new Seed("mes:bom:write", "维护 BOM", "ACTION", null, 0, "mes:bom:menu"),
            new Seed("mes:order:menu", "生产订单", "MENU", "/production-orders", 42, "mes:directory"),
            new Seed("mes:order:read", "查看生产订单", "ACTION", null, 0, "mes:order:menu"),
            new Seed("mes:order:write", "维护生产订单", "ACTION", null, 0, "mes:order:menu"),
            new Seed("finance:directory", "财务管理", "DIRECTORY", null, 50, null),
            new Seed("finance:menu", "应收应付", "MENU", "/finance", 51, "finance:directory"),
            new Seed("finance:read", "查看财务", "ACTION", null, 0, "finance:menu"),
            new Seed("finance:write", "收付款核销", "ACTION", null, 0, "finance:menu"),
            new Seed("dashboard:menu", "经营看板", "MENU", "/dashboard", 52, "finance:directory"),
            new Seed("dashboard:read", "查看看板", "ACTION", null, 0, "dashboard:menu"),
            new Seed("demo:fault:write", "AT 故障演示", "ACTION", null, 0, null),
            new Seed("demo:stock:write", "演示期初库存初始化", "ACTION", null, 0, null)
    );

    public static final Map<String, Set<String>> ROLE_GRANTS = Map.of(
            "SALES", Set.of("workspace:menu", "crm:directory", "crm:customer:menu", "crm:customer:read",
                    "crm:customer:write", "crm:contact:menu", "crm:contact:read", "crm:contact:write",
                    "crm:opportunity:menu", "crm:opportunity:read", "crm:opportunity:write",
                    "crm:follow-up:menu", "crm:follow-up:read", "crm:follow-up:write",
                    "sales:order:menu", "sales:order:read", "sales:order:write", "inventory:directory",
                    "inventory:item:read", "inventory:warehouse:read", "inventory:stock:menu",
                    "inventory:stock:read"),
            "PURCHASE", Set.of("workspace:menu", "purchase:directory", "purchase:supplier:menu",
                    "purchase:supplier:read", "purchase:supplier:write", "purchase:order:menu",
                    "purchase:order:read", "purchase:order:write", "inventory:item:read",
                    "inventory:warehouse:read", "inventory:directory", "inventory:stock:menu",
                    "inventory:stock:read"),
            "WAREHOUSE", Set.of("workspace:menu", "crm:directory", "sales:order:menu", "sales:order:read",
                    "sales:shipment:write", "purchase:directory", "purchase:order:menu", "purchase:order:read",
                    "purchase:receipt:write", "inventory:directory", "inventory:item:menu",
                    "inventory:item:read", "inventory:item:write", "inventory:warehouse:menu",
                    "inventory:warehouse:read", "inventory:warehouse:write", "inventory:stock:menu",
                    "inventory:stock:read"),
            "PRODUCTION", Set.of("workspace:menu", "mes:directory", "mes:bom:menu", "mes:bom:read",
                    "mes:bom:write", "mes:order:menu", "mes:order:read", "mes:order:write",
                    "inventory:item:read", "inventory:warehouse:read", "inventory:directory",
                    "inventory:stock:menu", "inventory:stock:read"),
            "FINANCE", Set.of("workspace:menu", "finance:directory", "finance:menu", "finance:read",
                    "finance:write", "dashboard:menu", "dashboard:read")
    );

    private PermissionCatalog() {
    }
}
