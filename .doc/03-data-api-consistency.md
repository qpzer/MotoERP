# MotoERP 数据、接口与一致性设计规格

- 文档状态：已确认
- 本文档是状态机、事务边界和事件契约的实现依据
- 通用业务规则见 `01-requirements.md`

## 1. 通用数据规范

1. 表名使用小写蛇形命名，并带服务前缀，例如 `sales_order`、`inv_stock`、`fin_receivable`。
2. 主键统一为 `id BIGINT`；业务单号单独存储并建立唯一索引。ER 图不重复展开通用的审计字段。
3. 常规业务表包含 `created_at`、`updated_at`；需要状态迁移或金额并发的表包含 `version INT`。
4. 时间使用 UTC；金额 `DECIMAL(18,2)`，数量 `DECIMAL(18,3)`，单价 `DECIMAL(18,2)`。
5. 状态字段使用大写枚举字符串，禁止依赖数据库枚举类型的隐式顺序。
6. **本项目五个业务 Schema 及其自建技术表的所有关系统一采用逻辑外键，不创建数据库 `FOREIGN KEY` 约束。** 同 Schema 主从/关联/自引用、跨 Schema 引用、多态 `owner/biz/target` 引用、当前指令指针、审计用户 ID、快照和技术表引用均适用，不设例外；中间件自身 Schema 使用对应官方初始化 SQL。
7. 主键、非空约束、唯一约束、检查约束和普通/唯一索引仍按业务不变量使用；它们不能替代逻辑外键的目标存在性及归属校验。
8. 应用写入或修改引用时，必须校验目标存在、类型正确、归属匹配且状态允许；相关写入及状态变化在同一本地事务中完成。跨服务目标按业务节点通过服务 API 校验，不跨 Schema Join。
9. 首版业务 API 不提供主数据、单据或历史记录的物理删除，使用停用、取消或归档保留引用目标；草稿明细只能通过所属草稿单的事务维护。库存流水、事件、消费记录和核销记录不得因主数据停用而删除。
10. 所有列表接口默认分页，单页大小和排序字段必须有服务端上限与白名单。
11. ER 图中所有关系均使用虚线，表示逻辑关联而非数据库约束；`FK` 仅表示逻辑外键，`PK/FK/UK` 只标注单列键，联合唯一约束在图后单独说明。

## 2. 数据所有权、ER 关系与核心实体

以下 ER 图同时用于核对表归属、关系基数和应用约束。图中保留实现所需核心字段，统一的 `id/created_at/updated_at/version` 规则不在每段文字中重复。

### 2.1 逻辑外键与完整性约定

- 关系端的 `|` 表示一、`{` 表示多、`o` 表示可选。例如 `||..o{` 表示一端必须存在、另一端可以有零到多条；`o|..o|` 表示可选的一对一来源关系。
- 实线、虚线不再用于区分物理/逻辑外键：本文所有 ER 关系统一画虚线，不能据此生成 `FOREIGN KEY`、级联更新或级联删除。
- **所有关联字段均标注 `FK` 和双引号备注，备注必须写出目标 `表.字段`。** 同 Schema 示例为 `bigint order_id FK "关联 SALES_ORDER.id"`；跨 Schema 增加 Schema 前缀，多态关联列出判别字段和全部候选目标。
- 当前指令指针及可空来源在备注中注明“可空”和归属条件；来源快照 ID 注明“来源快照”，不能据此进行跨 Schema 实时 Join。没有固定目标表的技术追溯字段须说明动态判别方式及“仅追溯”。
- 同 Schema 写入由所属服务在本地事务中校验目标及归属；唯一约束防止重复关联，乐观锁/条件更新防止状态并发冲突。跨服务一致性仍按第 6～9 节的事件、幂等和事务规则处理。
- 被引用的主数据只停用不删除，以保留逻辑目标并维持历史可追溯。逻辑外键不能防止绕过应用的直接 SQL 写入，数据库账号仍须按服务隔离并限制权限。
- 所有逻辑外键列及常用业务来源列必须显式建立索引；没有数据库外键自动带来的索引。唯一约束与查询索引分开评审，不重复建等价索引。
- P6 提供只读完整性核对 SQL `deploy/mysql/checks/integrity.sql`，当前 163 项检查，覆盖同 Schema 和跨 Schema 的逻辑引用、归属、状态一致性、库存数量、财务金额、Outbox/Inbox 和幂等记录；核对只报告异常，不自动补写或删除业务数据。Sales Inbox 检查对没有生产方 Outbox 行的故意迟到事件只校验 UUID 和 `payload_hash` 格式，生产方事件存在时必须严格匹配消费者和事件类型。

### 2.2 `erp_system`：系统权限

```mermaid
erDiagram
    SYS_USER ||..o{ SYS_USER_ROLE : has
    SYS_ROLE ||..o{ SYS_USER_ROLE : grants
    SYS_ROLE ||..o{ SYS_ROLE_PERMISSION : grants
    SYS_PERMISSION ||..o{ SYS_ROLE_PERMISSION : assigned_by
    SYS_PERMISSION o|..o{ SYS_PERMISSION : parent_child

    SYS_USER {
        bigint id PK
        varchar username UK
        varchar password_hash
        varchar display_name
        varchar status
        int version
    }
    SYS_ROLE {
        bigint id PK
        varchar code UK
        varchar name
        varchar status
    }
    SYS_PERMISSION {
        bigint id PK
        bigint parent_id FK "关联 SYS_PERMISSION.id，可空"
        varchar code UK
        varchar name
        varchar type
        varchar route_path
        int sort
    }
    SYS_USER_ROLE {
        bigint id PK
        bigint user_id FK "关联 SYS_USER.id"
        bigint role_id FK "关联 SYS_ROLE.id"
    }
    SYS_ROLE_PERMISSION {
        bigint id PK
        bigint role_id FK "关联 SYS_ROLE.id"
        bigint permission_id FK "关联 SYS_PERMISSION.id"
    }
```

关系与约束：

- `sys_user_role(user_id, role_id)` 联合唯一，`sys_role_permission(role_id, permission_id)` 联合唯一。
- 分配用户角色或角色权限时，必须在本地事务中校验目标用户、角色和权限存在，由联合唯一约束防止重复关联。
- `sys_permission.parent_id` 可空并逻辑引用 `sys_permission.id`；应用必须校验父节点存在，防止父节点形成环，且目录/菜单层级符合类型规则。
- 首版不提供用户、角色、权限及其关联记录的物理删除；解除关联不得绕过权限校验，历史引用不得因此失效。
- 密码哈希、JWT 私钥和令牌注销记录不得出现在业务查询接口中。

### 2.3 `erp_sales`：CRM、销售与发货

```mermaid
erDiagram
    CRM_CUSTOMER ||..o{ CRM_CONTACT : has
    CRM_CUSTOMER ||..o{ CRM_OPPORTUNITY : owns
    CRM_CUSTOMER ||..o{ CRM_FOLLOW_UP : receives
    CRM_OPPORTUNITY o|..o{ CRM_FOLLOW_UP : contextualizes
    CRM_CUSTOMER ||..o{ SALES_ORDER : places
    CRM_OPPORTUNITY o|..o| SALES_ORDER : converts_to
    SALES_ORDER ||..|{ SALES_ORDER_LINE : contains
    SALES_ORDER ||..o{ SHIPMENT_INSTRUCTION : has_history
    SALES_ORDER o|..o| SHIPMENT_INSTRUCTION : points_current

    CRM_CUSTOMER {
        bigint id PK
        varchar code UK
        varchar name
        varchar phone
        varchar email
        varchar address
        bigint owner_id FK "跨 Schema 关联 erp_system.SYS_USER.id"
        varchar status
        int version
    }
    CRM_CONTACT {
        bigint id PK
        bigint customer_id FK "关联 CRM_CUSTOMER.id"
        varchar name
        varchar phone
        varchar email
        varchar position
        boolean is_primary
    }
    CRM_OPPORTUNITY {
        bigint id PK
        varchar code UK
        bigint customer_id FK "关联 CRM_CUSTOMER.id"
        varchar name
        decimal expected_amount
        bigint owner_id FK "跨 Schema 关联 erp_system.SYS_USER.id"
        varchar status
        int version
    }
    CRM_FOLLOW_UP {
        bigint id PK
        bigint customer_id FK "关联 CRM_CUSTOMER.id"
        bigint opportunity_id FK "关联 CRM_OPPORTUNITY.id，可空；须属于同一客户"
        varchar content
        datetime followed_at
        bigint created_by FK "跨 Schema 关联 erp_system.SYS_USER.id"
    }
    SALES_ORDER {
        bigint id PK
        varchar order_no UK
        bigint customer_id FK "关联 CRM_CUSTOMER.id"
        bigint opportunity_id FK, UK "关联 CRM_OPPORTUNITY.id，可空"
        bigint warehouse_id FK "跨 Schema 关联 erp_inventory.INV_WAREHOUSE.id"
        bigint current_shipment_id FK "关联 SHIPMENT_INSTRUCTION.id，可空；须属于当前订单"
        varchar status
        varchar last_error
        decimal total_amount
        varchar currency
        bigint created_by FK "跨 Schema 关联 erp_system.SYS_USER.id"
        int version
    }
    SALES_ORDER_LINE {
        bigint id PK
        bigint order_id FK "关联 SALES_ORDER.id"
        int line_no
        bigint item_id FK "跨 Schema 关联 erp_inventory.INV_ITEM.id"
        varchar item_code
        varchar item_name
        varchar unit
        decimal quantity
        decimal unit_price
        decimal line_amount
    }
    SHIPMENT_INSTRUCTION {
        bigint id PK
        varchar shipment_no UK
        bigint sales_order_id FK "关联 SALES_ORDER.id"
        bigint warehouse_id FK "跨 Schema 关联 erp_inventory.INV_WAREHOUSE.id"
        varchar request_id UK
        varchar status
        varchar failure_reason
        int version
    }
```

关系与约束：

- `sales_order.opportunity_id` 可空且唯一，是商机来源的唯一保存位置；`crm_opportunity` 不再冗余保存 `sales_order_id`，避免双向逻辑引用和更新不一致。MySQL 唯一索引允许多个 `NULL`，但不能有两张订单引用同一商机。
- 商机转单在一个本地事务中完成：校验 `OPEN`、创建含来源商机 ID 的销售草稿单、将商机改为 `WON`。
- `crm_follow_up.opportunity_id` 可空；非空时应用必须校验该商机属于同一 `customer_id`。跟进记录只追加。
- 创建联系人、商机、订单、订单行和发货指令时，必须在本地事务中校验相应逻辑外键目标存在且归属正确；停用客户不得删除或改写历史单据。
- 同一客户至多一个主要联系人，由服务层事务和条件更新保证。
- `sales_order_line(order_id, line_no)`、`(order_id, item_id)` 分别联合唯一；创建草稿和确认订单时至少一行。
- 一个订单可保留多张历史发货指令，但订单状态条件更新保证至多一张 `PROCESSING`。
- `current_shipment_id` 与 `shipment_instruction.sales_order_id` 都是逻辑引用。创建指令时校验订单，更新当前指针或处理结果时校验指令属于当前订单；迟到结果仍按第 3.2 节处理。
- `owner_id/created_by` 逻辑引用 `erp_system.sys_user.id`；`warehouse_id/item_id` 逻辑引用库存服务，均不建跨 Schema 外键。
- `outbox_event`、`inbox_message`、`idempotency_record` 见第 2.8、7、8 节。

### 2.4 `erp_purchase`：供应商、采购与收货

```mermaid
erDiagram
    PUR_SUPPLIER ||..o{ PURCHASE_ORDER : receives
    PURCHASE_ORDER ||..|{ PURCHASE_ORDER_LINE : contains
    PURCHASE_ORDER ||..o{ RECEIPT_INSTRUCTION : has_history
    PURCHASE_ORDER o|..o| RECEIPT_INSTRUCTION : points_current

    PUR_SUPPLIER {
        bigint id PK
        varchar code UK
        varchar name
        varchar contact_name
        varchar phone
        varchar email
        varchar address
        varchar status
        int version
    }
    PURCHASE_ORDER {
        bigint id PK
        varchar order_no UK
        bigint supplier_id FK "关联 PUR_SUPPLIER.id"
        bigint warehouse_id FK "跨 Schema 关联 erp_inventory.INV_WAREHOUSE.id"
        bigint current_receipt_id FK "关联 RECEIPT_INSTRUCTION.id，可空；须属于当前采购订单"
        varchar status
        varchar last_error
        decimal total_amount
        varchar currency
        bigint created_by FK "跨 Schema 关联 erp_system.SYS_USER.id"
        int version
    }
    PURCHASE_ORDER_LINE {
        bigint id PK
        bigint order_id FK "关联 PURCHASE_ORDER.id"
        int line_no
        bigint item_id FK "跨 Schema 关联 erp_inventory.INV_ITEM.id"
        varchar item_code
        varchar item_name
        varchar unit
        decimal quantity
        decimal unit_price
        decimal line_amount
    }
    RECEIPT_INSTRUCTION {
        bigint id PK
        varchar receipt_no UK
        bigint purchase_order_id FK "关联 PURCHASE_ORDER.id"
        bigint warehouse_id FK "跨 Schema 关联 erp_inventory.INV_WAREHOUSE.id"
        varchar request_id UK
        varchar status
        varchar failure_reason
        int version
    }
```

关系与约束：

- `purchase_order_line(order_id, line_no)`、`(order_id, item_id)` 分别联合唯一；创建草稿和审批时至少一行。
- 创建采购订单、订单行和收货指令时，必须在本地事务中校验逻辑外键目标存在且归属正确；停用供应商不得删除或改写历史单据。
- 一个采购订单可有多张历史收货指令，但状态条件更新保证至多一张 `PROCESSING`。
- `current_receipt_id` 与 `receipt_instruction.purchase_order_id` 都是逻辑引用。创建指令时校验采购订单，更新当前指针或处理结果时校验指令属于当前采购订单；迟到结果仍按第 3.3 节处理。
- `created_by` 逻辑引用系统用户，`warehouse_id/item_id` 逻辑引用库存服务，不建跨 Schema 外键。
- 本 Schema 包含 `outbox_event`、`inbox_message`、`idempotency_record`，不建 Seata `undo_log`。

### 2.5 `erp_inventory`：产品、库存与生产

```mermaid
erDiagram
    INV_ITEM ||..o{ INV_STOCK : stocked_as
    INV_WAREHOUSE ||..o{ INV_STOCK : stores
    INV_ITEM ||..o{ INV_STOCK_RESERVATION : reserves
    INV_WAREHOUSE ||..o{ INV_STOCK_RESERVATION : reserves_at
    INV_ITEM ||..o{ INV_STOCK_LEDGER : moves
    INV_WAREHOUSE ||..o{ INV_STOCK_LEDGER : moves_at
    INV_STOCK ||..o{ INV_STOCK_LEDGER : opening_balance
    INV_ITEM ||..o{ MES_BOM : defined_as
    MES_BOM ||..|{ MES_BOM_LINE : contains
    INV_ITEM ||..o{ MES_BOM_LINE : component
    MES_BOM ||..o{ MES_PRODUCTION_ORDER : released_as
    INV_ITEM ||..o{ MES_PRODUCTION_ORDER : produces
    INV_WAREHOUSE ||..o{ MES_PRODUCTION_ORDER : produced_at
    MES_PRODUCTION_ORDER ||..o{ MES_PRODUCTION_MATERIAL : snapshots
    INV_ITEM ||..o{ MES_PRODUCTION_MATERIAL : component
    MES_PRODUCTION_ORDER o|..o{ INV_STOCK_RESERVATION : logical_owner

    INV_ITEM {
        bigint id PK
        varchar code UK
        varchar name
        varchar item_type
        varchar unit
        varchar status
        int version
    }
    INV_WAREHOUSE {
        bigint id PK
        varchar code UK
        varchar name
        varchar location
        varchar status
        int version
    }
    INV_STOCK {
        bigint id PK
        bigint item_id FK "关联 INV_ITEM.id"
        bigint warehouse_id FK "关联 INV_WAREHOUSE.id"
        decimal on_hand_qty
        decimal reserved_qty
        int version
    }
    INV_STOCK_RESERVATION {
        bigint id PK
        varchar request_id "整单稳定请求号；与 owner_line_id 联合唯一"
        varchar owner_type "决定 owner_id 和 owner_line_id 的目标表"
        bigint owner_id FK "按 owner_type 关联 erp_sales.SALES_ORDER.id 或 MES_PRODUCTION_ORDER.id"
        bigint owner_line_id FK "按 owner_type 关联 erp_sales.SALES_ORDER_LINE.id 或 MES_PRODUCTION_MATERIAL.id"
        bigint item_id FK "关联 INV_ITEM.id"
        bigint warehouse_id FK "关联 INV_WAREHOUSE.id"
        decimal quantity
        varchar status
    }
    INV_STOCK_LEDGER {
        bigint id PK
        varchar movement_no UK
        varchar request_id
        varchar movement_type
        int line_no
        varchar biz_type "决定 biz_id 和 biz_line_id 的目标表"
        bigint biz_id FK "按 biz_type 关联 erp_sales.SHIPMENT_INSTRUCTION.id、erp_purchase.RECEIPT_INSTRUCTION.id、MES_PRODUCTION_ORDER.id；OPENING_BALANCE 时关联库存 Schema 的 INV_STOCK.id"
        bigint biz_line_id FK "按 biz_type 关联 erp_sales.SALES_ORDER_LINE.id、erp_purchase.PURCHASE_ORDER_LINE.id 或 MES_PRODUCTION_MATERIAL.id；期初或生产完工等无业务行来源时可空"
        bigint item_id FK "关联 INV_ITEM.id"
        bigint warehouse_id FK "关联 INV_WAREHOUSE.id"
        decimal on_hand_delta
        decimal reserved_delta
        datetime occurred_at
    }
    MES_BOM {
        bigint id PK
        bigint product_item_id FK "关联 INV_ITEM.id"
        int bom_version
        varchar status
        varchar remark
    }
    MES_BOM_LINE {
        bigint id PK
        bigint bom_id FK "关联 MES_BOM.id"
        int line_no
        bigint component_item_id FK "关联 INV_ITEM.id"
        decimal quantity
    }
    MES_PRODUCTION_ORDER {
        bigint id PK
        varchar order_no UK
        bigint product_item_id FK "关联 INV_ITEM.id"
        bigint warehouse_id FK "关联 INV_WAREHOUSE.id"
        decimal planned_qty
        bigint bom_id FK "关联 MES_BOM.id"
        int bom_version "与所关联 MES_BOM.bom_version 一致"
        varchar status
        int version
    }
    MES_PRODUCTION_MATERIAL {
        bigint id PK
        bigint production_order_id FK "关联 MES_PRODUCTION_ORDER.id"
        int line_no
        bigint component_item_id FK "关联 INV_ITEM.id"
        decimal required_qty
        decimal issued_qty
    }
```

关系与约束：

- `inv_stock(item_id, warehouse_id)` 联合唯一；`available_qty = on_hand_qty - reserved_qty` 由查询计算，不落库。
- `inv_stock_reservation(owner_type, owner_id, owner_line_id)` 联合唯一；`request_id` 在一次整单操作的全部行中相同，因此使用 `(request_id, owner_line_id)` 联合唯一而不是 `request_id` 单列唯一。每个 `request_id` 只能属于一个固定的 `owner_type/owner_id` 和完整行集合；重放必须逐项匹配，不能因首行相同就接受不同内容。
- `owner_type=MANUFACTURING_ORDER` 时，`owner_id` 关联 `mes_production_order.id`，`owner_line_id` 关联 `mes_production_material.id`；`owner_type=SALES_ORDER` 时分别跨 Schema 关联 `erp_sales.sales_order.id`、`erp_sales.sales_order_line.id`。应用必须校验来源、行号和归属。
- `inv_stock_ledger(request_id, movement_type, line_no)` 联合唯一；`biz_type/biz_id/biz_line_id` 是发货、收货、生产等多态逻辑来源，具体候选目标见 ER 备注和第 2.7 节。没有业务行来源的生产完工等流水允许 `biz_line_id=NULL`，不得用 0 代替缺失目标。`uk_inv_ledger_instruction` 是表达式唯一索引，仅对 `SALES_SHIPMENT`/`PURCHASE_RECEIPT` 的 `(biz_type,biz_id,movement_type,line_no)` 生成唯一键；不得省略行号或扩大为普通联合唯一，否则同一发货单的多行流水或同一销售订单的多行释放流水会冲突。
- 产品和仓库与库存、预占、流水之间均为逻辑外键。创建相关记录时由本地事务校验目标存在；产品和仓库只停用不物理删除，保证历史流水可以持续追溯主数据。
- `mes_bom(product_item_id, bom_version)` 联合唯一；`mes_bom_line(bom_id, component_item_id)` 联合唯一。保存 BOM 时校验产品及组件存在、类型正确；BOM 生效前至少一行，产品不能与自身组件相同。
- `mes_production_material(production_order_id, component_item_id)` 联合唯一；草稿生产订单可以尚无材料快照，下达后必须至少一行。
- 生产订单保存 `bom_id/bom_version`，材料表保存下达时快照；下达时在本地事务中校验 BOM、产品、仓库和组件目标及版本归属，BOM 后续变更不得修改已下达快照。
- 本 Schema 包含 `outbox_event`、`inbox_message`、`idempotency_record` 和 Seata `undo_log`。

### 2.6 `erp_accounting`：应收应付与核销

```mermaid
erDiagram
    FIN_RECEIVABLE o|..o{ FIN_SETTLEMENT : receipt_targets
    FIN_PAYABLE o|..o{ FIN_SETTLEMENT : payment_targets

    FIN_RECEIVABLE {
        bigint id PK
        varchar receivable_no UK
        varchar source_event_id FK, UK "跨 Schema 关联 erp_inventory.OUTBOX_EVENT.event_id"
        bigint source_shipment_id FK, UK "跨 Schema 关联 erp_sales.SHIPMENT_INSTRUCTION.id"
        bigint sales_order_id FK "跨 Schema 关联 erp_sales.SALES_ORDER.id，来源快照"
        varchar sales_order_no
        bigint customer_id FK "跨 Schema 关联 erp_sales.CRM_CUSTOMER.id，来源快照"
        varchar customer_code
        varchar customer_name
        decimal original_amount
        decimal settled_amount
        varchar status
        int version
    }
    FIN_PAYABLE {
        bigint id PK
        varchar payable_no UK
        varchar source_event_id FK, UK "跨 Schema 关联 erp_inventory.OUTBOX_EVENT.event_id"
        bigint source_receipt_id FK, UK "跨 Schema 关联 erp_purchase.RECEIPT_INSTRUCTION.id"
        bigint purchase_order_id FK "跨 Schema 关联 erp_purchase.PURCHASE_ORDER.id，来源快照"
        varchar purchase_order_no
        bigint supplier_id FK "跨 Schema 关联 erp_purchase.PUR_SUPPLIER.id，来源快照"
        varchar supplier_code
        varchar supplier_name
        decimal original_amount
        decimal settled_amount
        varchar status
        int version
    }
    FIN_SETTLEMENT {
        bigint id PK
        varchar settlement_no UK
        varchar request_id UK
        varchar settlement_type "RECEIPT 或 PAYMENT，决定 target_id 的目标表"
        bigint target_id FK "按 settlement_type 关联 FIN_RECEIVABLE.id 或 FIN_PAYABLE.id"
        decimal amount
        varchar method
        datetime paid_at
        bigint created_by FK "跨 Schema 关联 erp_system.SYS_USER.id"
        varchar remark
    }
```

关系与约束：

- `fin_settlement.target_id` 是多态逻辑外键：`RECEIPT` 指向 `fin_receivable.id`，`PAYMENT` 指向 `fin_payable.id`，两条关系均不生成数据库外键约束。
- 每次核销必须在一个本地事务中查询并锁定目标、校验类型和余额、插入核销记录、条件更新累计金额；目标不存在或类型不匹配必须失败。
- `fin_receivable.source_shipment_id/source_event_id`、`fin_payable.source_receipt_id/source_event_id` 分别是跨服务逻辑来源及消息幂等依据。
- 客户/供应商 ID 和名称是入账时快照，不要求源主数据仍处于启用状态，也不通过跨 Schema Join 查询实时名称。
- `created_by` 逻辑引用系统用户；会计 Schema 只有 `inbox_message` 和 `idempotency_record`，不需要 outbox 和 `undo_log`。
- 未核销余额统一计算为 `original_amount - settled_amount`，必须满足 `0 <= settled_amount <= original_amount`。

### 2.7 跨服务与多态逻辑引用

同 Schema 的逻辑外键目标见各分服务 ER 图；下图只补充核心跨服务来源。箭头上的字段表示逻辑关联，均不生成数据库外键，也不能用于跨 Schema Join。

```mermaid
flowchart LR
    subgraph SALES[erp_sales]
        SO[sales_order]
        SOL[sales_order_line]
        SHIP[shipment_instruction]
    end
    subgraph PURCHASE[erp_purchase]
        PO[purchase_order]
        POL[purchase_order_line]
        RECEIPT[receipt_instruction]
    end
    subgraph INVENTORY[erp_inventory]
        ITEM[inv_item]
        WH[inv_warehouse]
        MO[mes_production_order]
        RES[inv_stock_reservation]
        LEDGER[inv_stock_ledger]
    end
    subgraph ACCOUNTING[erp_accounting]
        AR[fin_receivable]
        AP[fin_payable]
    end

    SO -. "warehouse_id → INV_WAREHOUSE.id" .-> WH
    SOL -. "item_id → INV_ITEM.id" .-> ITEM
    SHIP -. "warehouse_id → INV_WAREHOUSE.id" .-> WH
    PO -. "warehouse_id → INV_WAREHOUSE.id" .-> WH
    POL -. "item_id → INV_ITEM.id" .-> ITEM
    RECEIPT -. "warehouse_id → INV_WAREHOUSE.id" .-> WH
    SO -. "RES.owner_id → SALES_ORDER.id" .-> RES
    MO -. "RES.owner_id → MES_PRODUCTION_ORDER.id" .-> RES
    SHIP -. "LEDGER.biz_id → SHIPMENT_INSTRUCTION.id" .-> LEDGER
    RECEIPT -. "LEDGER.biz_id → RECEIPT_INSTRUCTION.id" .-> LEDGER
    MO -. "LEDGER.biz_id → MES_PRODUCTION_ORDER.id" .-> LEDGER
    SHIP -. "AR.source_shipment_id → SHIPMENT_INSTRUCTION.id" .-> AR
    RECEIPT -. "AP.source_receipt_id → RECEIPT_INSTRUCTION.id" .-> AP
```

跨服务、多态与技术追溯引用规则：

| 引用字段 | 逻辑目标 | 完整性与一致性方式 |
| --- | --- | --- |
| `crm_customer.owner_id`、`crm_opportunity.owner_id`、各表 `created_by`、`idempotency_record.user_id` | `erp_system.sys_user.id` | 创建时从认证主体或用户服务校验；之后只保留 ID，不跨库 Join |
| `sales_order.warehouse_id`、`shipment_instruction.warehouse_id` | `erp_inventory.inv_warehouse.id` | 确认/创建指令时通过库存服务校验，保存 ID |
| `sales_order_line.item_id` | `erp_inventory.inv_item.id` | 确认时校验并保存编码、名称、单位和价格快照 |
| `purchase_order.warehouse_id`、`receipt_instruction.warehouse_id` | `erp_inventory.inv_warehouse.id` | 审批/创建指令时校验，保存 ID |
| `purchase_order_line.item_id` | `erp_inventory.inv_item.id` | 审批/入库时校验并保存快照 |
| `inv_stock_reservation.owner_id` | `erp_sales.sales_order.id` 或 `mes_production_order.id` | `owner_type` 判别目标，应用校验 |
| `inv_stock_reservation.owner_line_id` | `erp_sales.sales_order_line.id` 或 `mes_production_material.id` | 随 `owner_type` 判别目标；联合唯一约束防重 |
| `inv_stock_ledger.biz_id` | `erp_sales.shipment_instruction.id`、`erp_purchase.receipt_instruction.id` 或 `mes_production_order.id` | `biz_type` 判别目标；仅追加追溯 |
| `inv_stock_ledger.biz_line_id` | `erp_sales.sales_order_line.id`、`erp_purchase.purchase_order_line.id` 或 `mes_production_material.id` | 随 `biz_type` 判别目标；无业务行来源时为 NULL |
| `fin_receivable.source_shipment_id` | `erp_sales.shipment_instruction.id` | 来源唯一约束防止重复入账 |
| `fin_receivable.source_event_id` | `erp_inventory.outbox_event.event_id` | eventId 唯一约束与 Inbox 共同保证幂等 |
| `fin_payable.source_receipt_id` | `erp_purchase.receipt_instruction.id` | 来源唯一约束防止重复入账 |
| `fin_payable.source_event_id` | `erp_inventory.outbox_event.event_id` | eventId 唯一约束与 Inbox 共同保证幂等 |
| `fin_receivable.sales_order_id`、`fin_receivable.customer_id` | `erp_sales.sales_order.id`、`erp_sales.crm_customer.id` | 完成事件中的来源快照，不实时 Join |
| `fin_payable.purchase_order_id`、`fin_payable.supplier_id` | `erp_purchase.purchase_order.id`、`erp_purchase.pur_supplier.id` | 完成事件中的来源快照，不实时 Join |
| `fin_settlement.target_id` | `fin_receivable.id` 或 `fin_payable.id` | 本地事务按 `settlement_type` 校验类型、目标和余额 |
| `outbox_event.aggregate_id` | 按 `aggregate_type` 关联 `erp_sales.shipment_instruction.id` 或 `erp_purchase.receipt_instruction.id` | 可位于不同 Schema；仅追溯，不限制业务生命周期 |
| `inbox_message.event_id` | 生产者的 `outbox_event.event_id` | 跨 Schema 逻辑来源；与 `consumer_name` 联合唯一 |
| `idempotency_record.resource_id` | 按 `operation` 关联对应业务表的 `id`，无固定目标表 | 仅追溯，不要求目标必须存在，不限制业务生命周期 |

### 2.8 公共技术表与 Schema 分布

```mermaid
erDiagram
    OUTBOX_EVENT {
        bigint id PK
        varchar event_id UK "36 位 UUID 字符串，首次创建生成，重投不变"
        varchar aggregate_type "SHIPMENT 或 RECEIPT，决定 aggregate_id 的目标表"
        varchar aggregate_id FK "按 aggregate_type 关联 erp_sales.SHIPMENT_INSTRUCTION.id 或 erp_purchase.RECEIPT_INSTRUCTION.id，仅追溯"
        varchar event_type
        int event_version
        varchar topic
        varchar message_key "发货/收货业务单号；首次创建保存，重投不变"
        json payload "完整事件信封 JSON，创建后不可变"
        varchar trace_id "32 位小写十六进制，关联业务链路，非幂等键"
        varchar traceparent "创建事件时的 W3C 链路上下文，重投不变"
        varchar status
        int retry_count
        datetime next_retry_at
        datetime published_at
    }
    INBOX_MESSAGE {
        bigint id PK
        varchar event_id FK "跨 Schema 关联生产者 OUTBOX_EVENT.event_id"
        varchar consumer_name
        varchar payload_hash "规范化事件 JSON 的 SHA-256，识别同 ID 不同内容"
        datetime processed_at
    }
    IDEMPOTENCY_RECORD {
        bigint id PK
        bigint user_id FK "跨 Schema 关联 erp_system.SYS_USER.id"
        varchar operation "决定 resource_id 的业务类型及目标表"
        varchar idem_key
        varchar request_hash
        varchar status
        varchar resource_id FK "按 operation 关联对应业务表.id，仅追溯；无固定目标表"
        json response_snapshot
        datetime expires_at
    }
    UNDO_LOG {
        bigint id PK
        bigint branch_id "Seata 分支事务标识，不关联业务表"
        varchar xid "Seata 全局事务标识，不关联业务表"
        longblob rollback_info
        int log_status
        datetime log_created
        datetime log_modified
    }
```

技术表与业务表同样只使用逻辑引用，不建立数据库外键约束：

- `outbox_event` 通过 `aggregate_type/aggregate_id` 追溯来源；业务提交与 outbox 写入由同一事务保证。
- `inbox_message(consumer_name, event_id)` 联合唯一；不能只给 `event_id` 建全局唯一，因为不同消费者都要处理同一事件。
- `idempotency_record(user_id, operation, idem_key)` 联合唯一；`resource_id` 只是逻辑指针。
- `undo_log` 由 Seata 管理，字段和索引以最终锁定的 Seata 2.5.0 官方 SQL 为准，业务代码不得修改。

| Schema | Outbox | Inbox | Idempotency | Seata `undo_log` |
| --- | --- | --- | --- | --- |
| `erp_system` | 无 | 无 | 无 | 无 |
| `erp_sales` | 有：发货命令 | 有：发货结果 | 有 | 有：AT 预占/释放 |
| `erp_purchase` | 有：收货命令 | 有：收货结果 | 有 | 无 |
| `erp_inventory` | 有：出入库结果 | 有：出入库命令 | 有 | 有：AT 预占/释放 |
| `erp_accounting` | 无 | 有：完成事件 | 有 | 无 |

## 3. 权威状态机

状态迁移失败统一返回 HTTP 409，不能将重复不同请求当作成功。

### 3.1 商机

```text
OPEN ──转销售单──> WON
OPEN ──输单──────> LOST
```

- 只有 `OPEN` 可转单和标记输单。
- 转单与设置 `WON` 在同一本地事务内完成。

### 3.2 销售订单与发货指令

```text
销售订单：
DRAFT ──确认(AT + 预占)──> CONFIRMED
DRAFT ──取消─────────────> CANCELLED
CONFIRMED ──取消(AT + 释放)─> CANCELLED
CONFIRMED ──创建发货指令───> SHIPPING
SHIPPING ──当前指令完成────> SHIPPED
SHIPPING ──当前指令失败────> CONFIRMED

发货指令：
PROCESSING ──库存完成事件──> SUCCEEDED
PROCESSING ──库存失败事件──> FAILED
```

- 只有 `DRAFT` 可编辑。
- `CONFIRMED` 表示全部订单行已预占，不能绕过预占直接发货。
- 失败后可重新发货，新指令 ID 写入 `current_shipment_id`。
- 结果事件只处理与 `current_shipment_id` 匹配的指令；旧指令或迟到结果不得覆盖新状态。
- `SHIPPED`、`CANCELLED` 为终态。

### 3.3 采购订单与收货指令

```text
采购订单：
DRAFT ──审批─────────────> APPROVED
DRAFT ──取消─────────────> CANCELLED
APPROVED ──取消──────────> CANCELLED
APPROVED ──创建收货指令──> RECEIVING
RECEIVING ──当前指令完成─> RECEIVED
RECEIVING ──当前指令失败─> APPROVED

收货指令：
PROCESSING ──库存完成事件──> SUCCEEDED
PROCESSING ──库存失败事件──> FAILED
```

只有 `DRAFT` 可编辑；`RECEIVED` 和 `CANCELLED` 为终态。迟到事件处理规则与销售一致。

### 3.4 BOM 与生产订单

```text
BOM：
DRAFT ──生效──> ACTIVE ──作废──> OBSOLETE

生产订单：
DRAFT ──下达(本地事务 + 全量预占)──> RELEASED
DRAFT ──取消─────────────────────> CANCELLED
RELEASED ──领料──────────────────> IN_PROGRESS
RELEASED ──取消(释放预占)────────> CANCELLED
IN_PROGRESS ──完工───────────────> COMPLETED
```

- `ACTIVE` BOM 不直接修改；需要变更时创建新版本。
- 同一产品至多一个 `ACTIVE` BOM。激活新版本时若已有生效版本，返回 409 并要求先显式作废旧版本，服务不会自动作废历史版本；`OBSOLETE` 保留历史，不提供物理删除。激活事务先锁定读取目标 BOM，再锁定对应产品行，之后才建立一致性读快照检查其他生效版本，避免并发激活共享旧快照；同产品竞争激活时一个成功，另一个返回 `MES_BOM_ACTIVE_EXISTS`。
- 草稿可通过所属 BOM 的本地事务整体替换物料行，不提供独立明细删除接口。生效时再次校验产品/组件状态、类型、数量、重复行和至少一行约束。
- 草稿只保存 `bom_id/bom_version`、产品、仓库和计划数量，尚未保存材料行；只有草稿可以修改，修改必须携带当前 `version`。
- 下达时锁定生产订单，校验原 BOM 为 `ACTIVE`，且 `bom_id`、产品、版本归属一致；校验产品、仓库及组件目标。每个材料快照的 `required_qty = mes_bom_line.quantity * planned_qty`，`issued_qty = 0`；数量乘积必须精确到 3 位小数且不超出 `DECIMAL(18,3)`，不能四舍五入隐藏误差。
- 下达后组件清单及数量来自 `mes_production_material` 快照，不再读取或重算 BOM；BOM 作废、新版本和产品/BOM 后续编辑不得改写已下达快照，也不得阻止已下达订单领料和完工。产品与仓库只停用不删除，历史引用始终可解析。
- 下达在一个本地事务内创建全部材料快照、`RESERVED` 预占及 `PRODUCTION_RESERVE` 流水；任一组件不可用或数量不足，整单回滚且生产订单仍为草稿。
- 草稿取消不操作库存。已下达未领料取消时，锁定并逐行校验预占来源、产品、仓库和数量，将整组预占改为 `RELEASED`，同时减少预占量并追加 `PRODUCTION_RELEASE` 流水；生产中及终态不能取消。
- 整单领料时校验全部材料快照与预占一致，逐行减少在手量和预占量，将预占改为 `CONSUMED`、`issued_qty` 改为 `required_qty`，追加 `PRODUCTION_ISSUE` 流水，并将订单改为 `IN_PROGRESS`。任一行失败整单回滚。
- 整单完工前校验所有材料已足额领用、预占均已消耗；为产成品库存行增加 `planned_qty`，追加一行 `PRODUCTION_COMPLETE` 流水，并将订单改为 `COMPLETED`。生产操作不写 Outbox、不发送 MQ、不生成财务凭证。
- `COMPLETED`、`CANCELLED` 为终态。所有状态操作先锁定本订单并检查当前 `version`，再使用包含原状态和版本的条件更新；不同幂等键的重复操作仍返回 409，不能静默成功。

### 3.5 库存预占与财务单据

```text
库存预占：RESERVED ──出库/领料──> CONSUMED
                   └─取消───────> RELEASED

应收/应付：OPEN ──部分核销──> PARTIALLY_SETTLED ──足额核销──> SETTLED
          OPEN ───────────────足额核销──────────────> SETTLED
```

`RESERVED` 只能迁移一次；库存操作必须同时满足预占状态和库存数量约束。

## 4. 库存不变量与操作规则

### 4.1 不变量

每次本地事务提交前必须满足：

```text
on_hand_qty >= 0
reserved_qty >= 0
on_hand_qty - reserved_qty >= 0
```

库存变化必须通过带数量条件的 `UPDATE` 完成，并检查受影响行数；不能使用“查询数量 → Java 计算 → 无条件覆盖”的方式。

### 4.2 各操作的数量变化

| 操作 | 在手量 | 预占量 | 预占记录 |
| --- | ---: | ---: | --- |
| 销售确认/生产下达预占 | 0 | `+qty` | 新建 `RESERVED` |
| 取消并释放预占 | 0 | `-qty` | `RELEASED` |
| 销售出库 | `-qty` | `-qty` | `CONSUMED` |
| 采购入库 | `+qty` | 0 | 无 |
| 生产领料 | `-qty` | `-qty` | `CONSUMED` |
| 生产完工 | `+qty` | 0 | 无 |

每个操作在同一本地事务中完成全部库存行、预占行和流水写入。任何一行失败，整个操作回滚。生产预占使用 `owner_type=MANUFACTURING_ORDER`；四类生产流水的 `biz_type=MANUFACTURING_ORDER`、`biz_id=生产订单.id`。预占、释放、领料流水的 `biz_line_id=mes_production_material.id`，行号取材料行号；完工流水没有业务行来源，`biz_line_id=NULL`、行号固定为 1。

### 4.3 库存请求身份

- 销售预占 `requestId`：`SO-CONFIRM:{salesOrderId}`。
- 销售释放 `requestId`：`SO-CANCEL:{salesOrderId}`。
- 生产预占 `requestId`：`MO-RELEASE:{productionOrderId}`；释放：`MO-CANCEL:{productionOrderId}`；领料：`MO-ISSUE:{productionOrderId}`；完工：`MO-COMPLETE:{productionOrderId}`。请求号由服务端根据已创建订单 ID 和动作生成，不接受客户端指定，也不使用 `Idempotency-Key` 代替。
- 生产操作只有一个状态迁移成功；相同幂等键重放返回首次响应，新幂等键的重复操作被状态机拒绝。若事务失败则库存、预占、材料和流水整体回滚，客户端可用原幂等键重试。
- 异步出库/入库使用命令事件的 `eventId` 作为 `requestId`，重投不会改变。
- 每个请求内以订单行号区分流水，唯一约束阻止同一条消息重复产生库存效果。

## 5. API 规格

### 5.1 通用协议

- 外部 API 前缀为 `/api`，服务间专用 API 前缀为 `/internal`；前端不得调用 `/internal`。
- 创建资源返回 201，普通同步成功返回 200，已接受但异步处理返回 202。
- 创建单据、确认、取消、发货、收货、生产状态迁移和核销必须携带 `Idempotency-Key`。
- 异步接口返回指令 ID、指令号和 `PROCESSING` 状态；客户端必须轮询或刷新最终结果。
- 列表参数统一为 `page`、`size` 和白名单 `sort`；页码从 1 开始，单页大小为 1～100。发货/收货历史列表同样返回 `PageResult`，不得退化为无上限数组。
- HTTP 使用 W3C `traceparent` 请求头传播链路上下文；Gateway、业务服务和 Feign 不各自发明 `X-Trace-Id` 等并行格式。`traceId` 是其中的 32 位小写十六进制链路标识，完整定义见第 6.1 节。
- 成功和错误响应都返回当前请求的 `traceId`，前端错误提示应展示或可复制该值，便于与日志对照。`traceId` 只用于诊断，不参与认证、授权或幂等判断。

统一响应结构：

```json
{
  "code": "OK",
  "message": "success",
  "data": {},
  "traceId": "4bf92f3577b34da6a225ce6b1cb48a69"
}
```

错误响应：

```json
{
  "code": "INV_STOCK_NOT_ENOUGH",
  "message": "产品 SKU-001 在仓库 WH-01 可用库存不足",
  "data": null,
  "traceId": "4bf92f3577b34da6a225ce6b1cb48a69",
  "fieldErrors": []
}
```

HTTP 状态语义：400 参数错误、401 未认证、403 无权限、404 资源不存在、409 状态/库存/幂等冲突、429 网关限流、503 依赖暂不可用。业务错误不能只返回 HTTP 200 加错误文本。不支持的方法返回 405 和统一错误结构。

429 只由 Gateway 的 Sentinel `gw-flow` 产生，错误码 `COMMON_RATE_LIMITED`，`data=null` 并带有效 `traceId`。503 `DEPENDENCY_UNAVAILABLE` 既用于 Redis/下游等依赖不可用，也用于 Sales 客户查询的慢调用熔断；查询熔断不改变写命令语义，写命令仍返回真实的 400/404/409 等业务错误，不得用降级结果伪装成功。

P2 的客户、供应商、产品、仓库、BOM 创建及 BOM 生效/作废也要求 `Idempotency-Key`。首次创建返回 201，同 Key 同请求重放返回 200 和首次保存的数据；更新主数据必须携带当前 `version`，失败时返回 409。客户 `ownerId` 在创建时取认证主体 `sub`，更新时保留原负责人，不能通过请求体伪造跨服务用户引用。System 的用户、角色和关联分配使用本 Schema 事务及唯一约束，不使用其他业务的幂等表。

### 5.2 认证与系统

```text
POST /api/auth/login
POST /api/auth/logout
GET  /api/auth/me
GET  /api/system/users
POST /api/system/users
PUT  /api/system/users/{id}
GET  /api/system/roles
POST /api/system/roles
PUT  /api/system/roles/{id}
PUT  /api/system/users/{id}/roles
PUT  /api/system/roles/{id}/permissions
GET  /api/system/permissions/tree
```

### 5.3 CRM 与销售

```text
GET/POST       /api/crm/customers
GET/PUT        /api/crm/customers/{id}
GET/POST       /api/crm/customers/{id}/contacts
GET/POST       /api/crm/opportunities
GET/PUT        /api/crm/opportunities/{id}
POST           /api/crm/opportunities/{id}/win
POST           /api/crm/opportunities/{id}/lose
POST           /api/crm/opportunities/{id}/convert
GET/POST       /api/crm/follow-ups

GET/POST       /api/sales/orders
GET/PUT        /api/sales/orders/{id}
POST           /api/sales/orders/{id}/confirm
POST           /api/sales/orders/{id}/cancel
POST           /api/sales/orders/{id}/shipments
GET            /api/sales/orders/{id}/shipments
GET            /api/sales/shipments/{shipmentId}
```

`win` 只标记赢单，`convert` 负责“赢单 + 创建草稿单”。实现时可让 `convert` 接受赢单前的开放商机，但不得要求先调用 `win` 才能转单。

P3 的受控故障演示接口为 `GET/POST /api/sales/demo/at-failure`，POST 请求体为 `{"enabled":true|false}`。接口只授予 ADMIN 的 `demo:fault:write` 权限，并要求显式演示模式；开关默认关闭、重启复位。它不是订单确认接口，也不能返回或伪造订单结果。

### 5.4 采购

```text
GET/POST       /api/purchase/suppliers
GET/PUT        /api/purchase/suppliers/{id}
GET/POST       /api/purchase/orders
GET/PUT        /api/purchase/orders/{id}
POST           /api/purchase/orders/{id}/approve
POST           /api/purchase/orders/{id}/cancel
POST           /api/purchase/orders/{id}/receipts
GET            /api/purchase/orders/{id}/receipts
GET            /api/purchase/receipts/{receiptId}
```

### 5.5 库存与生产

```text
GET/POST       /api/inventory/items
GET/PUT        /api/inventory/items/{id}
GET/POST       /api/inventory/warehouses
GET/PUT        /api/inventory/warehouses/{id}
GET            /api/inventory/stocks
GET            /api/inventory/stocks/summary
GET            /api/inventory/reservations
GET            /api/inventory/ledgers

GET/POST       /api/mes/boms
GET/PUT        /api/mes/boms/{id}
POST           /api/mes/boms/{id}/activate
POST           /api/mes/boms/{id}/obsolete
GET/POST       /api/mes/production-orders
GET/PUT        /api/mes/production-orders/{id}
POST           /api/mes/production-orders/{id}/release
POST           /api/mes/production-orders/{id}/issue
POST           /api/mes/production-orders/{id}/complete
POST           /api/mes/production-orders/{id}/cancel
```

生产订单请求及响应约定：

- 创建请求为 `{productItemId, warehouseId, plannedQty, bomId}`；`plannedQty` 必须大于 0 且符合 `DECIMAL(18,3)`。服务端根据所选 `ACTIVE` BOM 保存 `bom_version`，校验产品归属，生成 `MO-{yyyyMMdd}-{8 位大写十六进制随机后缀}` 单号，返回 201。更新只允许草稿，请求增加当前 `version`；更新沿用幂等组件，避免重试覆盖新修改。
- 列表使用 `page/size`，支持 `keyword`（单号及产品编码/名称）、`status`、`productItemId`、`warehouseId`，`sort` 白名单为 `createdAt/updatedAt/orderNo/plannedQty/status` 搭配 `asc/desc`，默认 `createdAt,desc`。读取需要 `mes:order:read`，创建、修改和状态操作需要 `mes:order:write`。
- 响应包含订单 ID/单号、产品及仓库 ID/编码/名称、单位、`plannedQty/bomId/bomVersion/status/version/createdAt/updatedAt` 和 `materials`。材料行包含 `id/lineNo/componentItemId/componentCode/componentName/unit/requiredQty/issuedQty`；草稿的 `materials` 为空数组，不能用实时 BOM 冒充已保存快照。
- 下达、取消、领料、完工的请求体均为 `{version}`，且必须有 `Idempotency-Key`；操作名分别为 `MES_PRODUCTION_RELEASE/CANCEL/ISSUE/COMPLETE`，成功同步返回最新完整订单。创建及更新操作名为 `MES_PRODUCTION_CREATE/UPDATE`。首次创建 201，同键重放创建 200；状态操作重放 200。
- 草稿或已下达订单的库存查询、领料、完工不改变请求体和材料快照。前端可通过 `bizType=MANUFACTURING_ORDER&bizId={生产订单.id}` 查询库存流水，通过相同 `ownerType/ownerId` 查询预占；不需要开放跨服务查询或通用库存调整接口。

不提供任意产品、数量或来源的公开库存增减接口。服务间预占及主数据校验接口：

```text
POST /internal/inventory/reservations
POST /internal/inventory/reservations/release
GET  /internal/inventory/catalog/items/{id}
GET  /internal/inventory/catalog/warehouses/{id}
```

预占请求包含 `requestId`、`ownerType`、`ownerId`、`warehouseId` 和订单行 `{lineId,lineNo,itemId,quantity}`；释放请求包含稳定 `requestId`、`ownerType`、`ownerId`。两类内部接口都要求有效 JWT 和相应权限，不能匿名开放或经前端直接调用。

`POST /api/inventory/demo/opening-stock` 是固定演示初始化命令，不接受任意产品、仓库、数量或业务来源，要求 ADMIN 的 `demo:stock:write` 权限、`Idempotency-Key` 和显式 `ERP_DEMO_OPENING_STOCK_ENABLED=true`。`scripts/init-demo.sh` 只在基础资料创建完成后调用；Inventory 以自己的稳定请求号写入期初库存和 `OPENING_BALANCE` 流水，重放不得重复增加库存。该端点不能演变为公开库存调整功能。

### 5.6 会计与看板

```text
GET            /api/accounting/receivables
GET            /api/accounting/receivables/{id}
POST           /api/accounting/receivables/{id}/settlements
GET            /api/accounting/payables
GET            /api/accounting/payables/{id}
POST           /api/accounting/payables/{id}/settlements
GET            /api/accounting/settlements
GET            /api/accounting/dashboard/summary
```

`GET /api/accounting/dashboard/summary` 要求 `dashboard:read`，响应为 `{salesAmount,purchaseAmount,receivableBalance,payableBalance}`。前两项分别汇总 `fin_receivable.original_amount`、`fin_payable.original_amount`，后两项分别汇总 `original_amount-settled_amount`；无记录时各项为 0。金额单位为人民币元，不使用浮点数在前端重新累加。

销售/采购金额只代表实际完成出库/入库后产生的应收/应付原始金额，不表示订单签订金额或现金收支；未核销余额包含 `OPEN/PARTIALLY_SETTLED`，结清记录贡献 0。前端另行调用 `GET /api/inventory/stocks/summary` 组合库存服务返回的在手、预占及可用数量，不跨 Schema Join，不计算无成本依据的利润或库存估值。库存**汇总**端点允许 `inventory:stock:read` 或 `dashboard:read`，使财务角色能够完成看板；库存明细分页、预占和流水仍只允许 `inventory:stock:read`，不能因看板权限而放行。两部分各自显示加载和错误状态；两种汇总权限均无时只展示会计数据并明确提示。

## 6. 事件契约

### 6.1 统一信封、事件身份与链路上下文

所有事件使用 JSON，并包含以下信封；字段名使用 camelCase：

```json
{
  "eventId": "7b0b3c08-63f8-4a6f-9f69-1b31f538c12f",
  "eventType": "SalesShipmentRequestedV1",
  "eventVersion": 1,
  "occurredAt": "2026-11-17T08:00:00Z",
  "traceId": "4bf92f3577b34da6a225ce6b1cb48a69",
  "aggregateType": "SHIPMENT",
  "aggregateId": "10001",
  "payload": {}
}
```

`outbox_event.payload` 保存**完整且创建后不可变的事件信封 JSON**，不只是最内层业务 `payload`。`event_id/event_type/trace_id` 等冗余列用于唯一约束、路由和检索，写入时必须与信封一致；中继直接发送已保存的信封，不在每次重试时重新生成字段或重组另一份事件。

- `eventType` 包含主版本；不兼容变更必须新增 `V2`，不得静默改变 `V1` 字段含义。
- 消息 Key 使用发货/收货业务单号；消费者不能依赖全局有序。
- 消费组名称按“服务 + 用途”固定命名，禁止启动时随机生成。

#### `event_id`：一条事件的稳定身份

1. `eventId` 使用 JDK `UUID.randomUUID().toString()` 生成的 36 位 UUID 字符串，由创建事件的应用服务生成，不使用数据库自增值、RocketMQ 消息 ID、`Idempotency-Key` 或 `traceId` 代替。
2. 在首次创建发货/收货指令或结果事件的本地事务中生成一次，同时写入 `outbox_event.event_id` 和完整信封。`outbox_event.id` 仅是表内主键，`event_id` 才是跨服务事件身份；`event_id` 的唯一约束是本表防重的最后防线。
3. 业务数据、Outbox 行和完整信封必须在同一本地事务提交。若事务回滚，这次 UUID 随未提交数据一起废弃，下次执行可以重新生成，因为此前没有已生效事件。
4. 中继发送失败、Broker 已成功但本地未标记、消费者重试和 DLQ 原消息重新驱动，都复用同一 Outbox 行或原消息中的 `eventId`，不得重新生成或新建一条同业务事件的 Outbox。
5. 明确的**新业务操作**必须创建新事件和新 `eventId`。不能只用订单号作为 `eventId`，否则同一订单的发货命令、完成、失败及后续新指令会互相冲突。

#### `trace_id`：一次业务链路的关联标识

首版采用 W3C Trace Context，通过 Micrometer Tracing + OpenTelemetry 创建和传播上下文，不部署 SkyWalking 等 APM 后端。两个字段不能混为一谈：

- `traceId`：32 位小写十六进制字符串，表示一条逻辑调用链；全零值非法，不是唯一约束，也不作为幂等键。
- `traceparent`：W3C 传播格式 `00-{traceId}-{spanId}-{flags}`，例如 `00-4bf92f3577b34da6a225ce6b1cb48a69-00f067aa0ba902b7-01`。其中 `spanId` 是 16 位小写十六进制的当前操作标识，全零值非法；`traceparent` 不是 `traceId`，不能写入响应的 `traceId` 字段。

分配与传播规则：

1. 浏览器可以不带链路上下文。Gateway 收到没有有效 `traceparent` 的外部请求时创建根上下文和新 `traceId`；收到合法上下文时沿用其 `traceId`，并为当前操作创建新的 `spanId`。无效上下文不得原样继续传播。
2. Gateway → 业务服务 → OpenFeign 的同步调用统一传递当前 `traceparent`，整条同步链保持同一 `traceId`。各服务不能自行更换 `traceId`，也不能把它当作认证或授权依据。
3. 没有上游上下文的独立定时任务创建新的根上下文。MQ 消费则必须从消息恢复上下文，不能把格式错误的消息静默包装成一条新链路后继续执行。
4. 创建 Outbox 时，将当前 `traceId` 写入信封和 `outbox_event.trace_id`，同时把创建时的 `traceparent` 持久化到 `outbox_event.traceparent`。`eventId`、完整信封、`traceId` 与该持久化 `traceparent` 在创建后不可变；发送时应显式携带链路上下文，并要求消息头中的 `traceId` 与信封一致。
5. 消费者根据消息头恢复上下文，为本次消费创建新的 `spanId`，并在日志 MDC 中记录同一 `traceId`、当前 `eventId`、服务名和必要业务单号。RocketMQ Binder 的自动传播不能作为默认假设，公共消息组件必须显式实现并在 P1 验证。
6. 消费者处理命令后创建完成/失败结果事件时，结果事件使用**新的 `eventId`**，沿用当前消费的 **`traceId`**，并保存当前消费操作的新 `traceparent`。因此一条业务链路可以包含多个事件和多个消费操作。
7. 重投稳定的是 Outbox 中持久化的 `eventId`、完整信封、`traceId` 和创建时的 `traceparent` 列，以及消费者的 Inbox 幂等结果；这些值不会因重投改变。但 SCA RocketMQ Binder 每次实际发送会为发送操作生成新的 `spanId`，因此落到 Broker 消息头上的 `traceparent` 的 `spanId` 可以不同。验收应断言 `eventId`、信封内容/哈希和 `traceId` 不变，不能把 wire `traceparent` 逐字节不变当作条件；消费端始终恢复同一 `traceId`，并为本次消费生成新的 `spanId`。首版日志至少输出 `traceId`，不要求展示完整 Span 拓扑。

#### 两类标识与重试的关系

| 场景 | `eventId` | `traceId` / `traceparent` | 业务效果 |
| --- | --- | --- | --- |
| 首次创建命令事件 | 新生成 | 使用当前链路；无上游则新建根链路 | 业务指令与 Outbox 同事务提交 |
| Outbox/MQ 发送重试、Broker 重投、DLQ 原消息重驱 | 不变 | `traceId` 与 Outbox 持久化 `traceparent` 不变；Binder 重新发送时 wire `spanId` 可变，Broker 原消息重投复用原消息头 | 依靠 Inbox 和业务唯一约束防止重复效果 |
| 命令处理后的完成/失败结果事件 | 新生成 | `traceId` 沿用；`traceparent` 使用当前消费操作 | 与消费 Inbox、业务变更同事务提交 |
| 同一 HTTP 幂等请求重复到达 | 不新建事件，仍返回原指令 | 原 Outbox 的链路不变；响应使用本次 HTTP 请求的链路 | 不重复创建指令或 Outbox |
| 明确发起另一张发货/收货指令 | 新生成 | 通常来自新的 HTTP 业务链路 | 作为新业务操作处理 |

`eventId` 回答“这是哪一条事件、是否已经消费”，`traceId` 回答“这些日志和事件属于哪次业务链路”。一个 `traceId` 可以对应多个 `eventId`，所以不能用 `traceId` 替代事件幂等；相同 `eventId` 的重投也不应被误计为新的业务操作。

### 6.2 Topic 与发布/订阅关系

| Topic | 生产者 | 消费者 | 事件 |
| --- | --- | --- | --- |
| `erp-sales-shipment-requested` | Sales | Inventory | `SalesShipmentRequestedV1` |
| `erp-purchase-receipt-requested` | Purchase | Inventory | `PurchaseReceiptRequestedV1` |
| `erp-sales-shipment-completed` | Inventory | Sales、Accounting | `SalesShipmentCompletedV1` |
| `erp-sales-shipment-failed` | Inventory | Sales | `SalesShipmentFailedV1` |
| `erp-purchase-receipt-completed` | Inventory | Purchase、Accounting | `PurchaseReceiptCompletedV1` |
| `erp-purchase-receipt-failed` | Inventory | Purchase | `PurchaseReceiptFailedV1` |

同一完成 Topic 的不同服务使用不同消费组，各自收到一份消息。

### 6.3 销售发货命令

`SalesShipmentRequestedV1.payload`：

```json
{
  "shipmentId": 1001,
  "shipmentNo": "SH202611170001",
  "salesOrderId": 2001,
  "salesOrderNo": "SO202611170001",
  "customerId": 3001,
  "customerCode": "CU001",
  "customerName": "演示客户",
  "warehouseId": 4001,
  "totalAmount": 1200.00,
  "lines": [
    {
      "salesOrderLineId": 5001,
      "lineNo": 1,
      "itemId": 6001,
      "itemCode": "SKU-001",
      "itemName": "演示产品",
      "unit": "PCS",
      "quantity": 10.000,
      "unitPrice": 120.00,
      "lineAmount": 1200.00
    }
  ]
}
```

`SalesShipmentCompletedV1.payload` 保留上述单据、客户和金额快照，并增加 `completedAt`。会计只以完成事件入账，库存服务只透传财务快照，不修改价格或金额。

`SalesShipmentFailedV1.payload` 至少包含 `shipmentId`、`salesOrderId`、`errorCode`、`errorMessage` 和 `failedAt`，不包含应收生成指令。

### 6.4 采购收货命令

`PurchaseReceiptRequestedV1.payload` 与销售命令同构，但使用：

- `receiptId`、`receiptNo`、`purchaseOrderId`、`purchaseOrderNo`；
- `supplierId`、`supplierCode`、`supplierName`；
- `purchaseOrderLineId` 及对应产品、数量、单价和金额行。

`PurchaseReceiptCompletedV1` 增加 `completedAt`；`PurchaseReceiptFailedV1` 包含收货单、采购单、错误码、错误信息和失败时间。

## 7. Outbox、Inbox 与重试

### 7.1 `outbox_event`

核心字段：

- `event_id` 唯一、`aggregate_type`、`aggregate_id`、`event_type`、`event_version`。
- `topic`、`message_key`（发货/收货业务单号）、`payload`（完整事件信封）、`trace_id`、`traceparent`、`status`、`retry_count`、`next_retry_at`。
- `created_at`、`published_at`、`last_error`；`message_key` 与其他事件身份字段一样在创建后不可变，重投不得改用 MQ 消息 ID 或新的业务单号。
- `event_id` 建唯一索引，`trace_id` 建普通索引用于链路查询；`traceparent` 不建唯一约束，因为同一链路包含多个操作。

`status` 只有 `NEW` 和 `PUBLISHED`。业务数据与 Outbox 必须在同一本地事务内写入。`event_id`、信封 `payload`、`trace_id`、`traceparent`、事件类型和版本在创建后不可变；重试只能修改 `status`、`retry_count`、`next_retry_at`、`published_at` 和 `last_error` 等投递状态。这里的不可变指 Outbox 持久化列，不代表 Binder 写到 wire 上的 `traceparent` 逐字节不变。

中继默认每 2 秒读取一批到期 `NEW` 记录，批次和间隔可配置：

1. 从原行取得完整信封及持久化 `traceparent`，使用原 `eventId` 和同一信封构造 RocketMQ 消息体，并在发送时显式传递同一 `traceId` 的链路上下文，不调用 UUID 生成器，也不开启新事件。
2. 同步发送 RocketMQ，并确认 Broker 返回成功。
3. 成功后更新为 `PUBLISHED`。
4. 失败时增加 `retry_count`，按有上限的退避时间更新 `next_retry_at`，继续保留 `NEW`。
5. 若发送成功但更新状态前宕机，重启后会以**相同 `event_id`、相同信封和相同 `traceId`**再次发送；SCA RocketMQ Binder 会为本次发送生成新的 `spanId`，wire `traceparent` 的 `spanId` 允许不同。这是允许的重复，消费者必须幂等。
6. 首版每个生产者单实例运行，不实现多实例 Outbox 抢锁；未来扩容需增加行锁/任务分片，但仍不得通过重新生成事件身份来解决并发投递。

HTTP 请求幂等与事件重投是两层机制：同一 `Idempotency-Key` 的成功重试返回首次保存的指令，不再次插入 Outbox；Outbox 已提交后的任何 MQ 重试则保留首次事件身份。两层都不能用 `traceId` 代替。

### 7.2 `inbox_message`

核心字段：`event_id`、`consumer_name`、`payload_hash`、`processed_at`，`(consumer_name, event_id)` 唯一。`payload_hash` 是对完整事件信封的规范化 JSON 计算的 SHA-256，不包含 MQ 传输头；同一事件的不同消费者使用相同算法。

消费者处理顺序：

1. 校验信封必填字段、事件版本、UUID/时间格式，以及 MQ `traceparent` 的 W3C 格式和其与信封 `traceId` 的一致性。
2. 从消息头恢复链路上下文，将 `traceId/eventId/consumerName` 和必要业务单号放入日志 MDC。
3. 计算 `payload_hash`，在本地事务中插入 Inbox，再执行业务状态/库存/财务变更，并按需写结果 Outbox。
4. 结果 Outbox 必须生成新的 `eventId`，沿用当前 `traceId`，保存当前消费操作的 `traceparent`；它与 Inbox 和业务变更同事务提交。
5. 提交后再向 MQ 确认成功。若提交成功但确认失败，Broker 重投后由 Inbox 阻止第二次业务效果。

重复消息不能只凭唯一键冲突就盲目确认成功：

- 唯一键冲突且已保存的 `payload_hash` 相同：确认是同一事件的正常重复，跳过业务效果并向 MQ 确认成功。
- 唯一键冲突但 `payload_hash` 不同：属于 `EVENT_ID_PAYLOAD_CONFLICT`，说明同一事件身份被用于不同内容；不得覆盖原 Inbox、执行新业务或按正常重复确认成功，必须记录告警并进入失败/DLQ 与人工核查流程。
- 首次处理事务回滚时 Inbox 也回滚，后续重投可以重新执行；不能留下“已处理”记录却没有业务效果。

业务、系统和契约异常分开处理：

- 可预期的库存不足、状态不匹配等业务失败：库存操作在外层消费事务内使用 `PROPAGATION_NESTED` 保存点；失败时回滚该保存点内的全部库存/预占/流水，再写失败结果 Outbox 并与 Inbox 一起提交，不反复重试同一无效命令；结果事件仍遵循“新 `eventId`、原 `traceId`”。不能先执行部分库存更新、捕获异常后直接在外层事务提交。
- 数据库断开、未知异常等系统故障：事务回滚并抛出异常，由 RocketMQ 使用原 `eventId` 和原链路上下文重试。
- 信封或链路上下文非法、`eventId` 与内容冲突等契约/数据异常：不得伪造新 `traceId` 后继续处理，不得产生业务效果，按失败重试、DLQ 和人工修复流程处理。
- 超过重试上限的消息进入 RocketMQ 对应消费组的 DLQ。重新驱动原消息时不得修改 `eventId`、`traceId` 或业务内容；演示手册必须说明检查和恢复办法，不能简单删除或以新事件绕过幂等记录。

## 8. 请求幂等与并发控制

### 8.1 `idempotency_record`

核心字段：

- `user_id`、`operation`、`idem_key`、`request_hash`、`status`。
- `resource_id`、`response_snapshot`、`created_at`、`expires_at`。
- `(user_id, operation, idem_key)` 唯一；`(operation, resource_id)` 建普通索引用于按业务类型和结果追溯，不重复建立以 `user_id` 为前缀的等价索引。

规则：

1. 相同用户、操作和 Key，且请求体哈希相同：返回首次已保存结果；异步操作返回同一指令。
2. 相同 Key 但请求体不同：返回 `IDEMPOTENCY_CONFLICT`。
3. 首个请求仍在处理：返回 `IDEMPOTENCY_IN_PROGRESS`，不能并发执行第二次。
4. 记录设置过期时间；业务唯一约束仍是最终防线，不能只依赖定期清理后的幂等表。
5. 事务失败时不得留下可被误认为成功的响应快照。

P2 实现补充：

- `request_hash` 使用规范化请求 JSON 的 SHA-256，幂等身份为认证用户 `sub + operation + Idempotency-Key`；Key 须为 8～128 位受限字符，不能由不同用户或不同操作互相重放。
- 首次插入 `IN_PROGRESS` 记录，业务写入和 `COMPLETED` 响应快照在同一本地事务提交。发生业务或系统异常时记录 `FAILED`，不保存成功快照，允许相同 Key、相同请求体重试。
- 同 Key 已完成请求返回首次保存的数据快照，外层响应使用本次请求的 `traceId`，不会重新执行动作；`resource_id` 仅追溯，不作为跨服务物理关联。过期时间默认创建后 24 小时，P2 不提供定时清理任务，业务唯一约束始终保留。
- P2 已验证主数据/BOM 创建的重放与冲突，以及 BOM 生效/作废重放；处理中并发冲突由唯一索引和状态检查阻止。

P3 全局事务补充：

- `@GlobalTransactional` 位于 `IdempotencyService` 的外层入口，幂等完成快照与销售本地事务一起先提交，再由 Seata 完成全局提交；禁止在幂等组件已经开启的外层本地事务中才开启全局事务，否则会出现库存已全局提交而 Sales 本地回滚的窗口。
- 全局失败不保存成功快照。新建的幂等占位和失败状态可以随全局回滚一起消失，因此不承诺 AT 失败后一定保留 `FAILED` 行；相同 Key 必须能重新执行，业务与库存唯一约束仍是防重底线。普通本地事务的 P2 `FAILED` 语义保持不变。
- 草稿取消只走 Sales 本地事务；分派前的状态读取不能替代事务内的行锁、状态和版本条件复核。已确认订单的取消才开启 Sales + Inventory 的全局事务。

### 8.2 状态与金额并发

- 单据状态迁移使用 `WHERE id = ? AND status = ? AND version = ?` 或等价机制，受影响行数为零时返回冲突。
- 库存使用数量条件更新，并配合预占和流水唯一约束。
- 核销使用条件更新保证 `settled_amount + :amount <= original_amount`，受影响行数为零时重新查询并返回余额冲突。
- 所有多行操作固定按 `item_id`、`warehouse_id` 排序，降低死锁概率。
- 迟到事件先比较 `current_shipment_id/current_receipt_id`，不匹配的过期结果只记录，不覆盖当前状态。

## 9. 一致性矩阵

| 用例 | 事务方式 | 成功判据 | 失败与恢复 |
| --- | --- | --- | --- |
| 商机转销售草稿单 | Sales 本地事务 | 商机 WON 且只有一张草稿单 | 整体回滚；业务唯一约束防重 |
| 销售订单确认 | Seata AT：Sales + Inventory | 订单 CONFIRMED 且全部行 RESERVED | 任一分支失败全局回滚，无 MQ 事件 |
| 取消已确认销售订单 | Seata AT：Sales + Inventory | 订单 CANCELLED 且预占 RELEASED | 全局回滚 |
| 创建发货/收货指令 | Sales/Purchase 本地事务 + Outbox | 订单处理中、指令 PROCESSING、事件落库 | 中继持续重试，不重复创建指令 |
| 销售出库/采购入库 | Inventory 本地事务 + Inbox + Outbox | 库存、流水和结果事件同时提交 | 系统异常回滚并重投；业务失败发失败事件 |
| 更新销售/采购最终状态 | 对应服务本地事务 + Inbox | 当前指令和订单状态一致 | 重投幂等；迟到结果不覆盖 |
| 生成应收/应付 | Accounting 本地事务 + Inbox | 来源唯一且金额等于完成事件快照 | 服务恢复后继续消费，重复事件无重复效果 |
| 收款/付款核销 | Accounting 本地事务 | 核销记录与累计金额同时更新 | 超余额或并发冲突返回 409 |
| 生产下达/领料/完工/取消 | Inventory 本地事务 | 生产状态、库存、预占和流水一致 | 整单回滚，不使用 Seata/MQ |

## 10. 关键错误码

首版至少定义并文档化：

- `COMMON_VALIDATION_FAILED`、`COMMON_STATE_CONFLICT`、`COMMON_RESOURCE_NOT_FOUND`
- `IDEMPOTENCY_CONFLICT`、`IDEMPOTENCY_IN_PROGRESS`
- `EVENT_CONTRACT_INVALID`、`EVENT_ID_PAYLOAD_CONFLICT`
- `AUTH_INVALID_CREDENTIALS`、`AUTH_TOKEN_EXPIRED`、`AUTH_FORBIDDEN`
- `CRM_OPPORTUNITY_ALREADY_CONVERTED`
- `SALES_ORDER_NOT_CONFIRMABLE`、`SALES_SHIPMENT_IN_PROGRESS`、`SALES_STALE_SHIPMENT_RESULT`
- `PUR_ORDER_NOT_RECEIVABLE`、`PUR_RECEIPT_IN_PROGRESS`、`PUR_STALE_RECEIPT_RESULT`
- `INV_STOCK_NOT_ENOUGH`、`INV_RESERVATION_CONFLICT`、`INV_DUPLICATE_MOVEMENT`
- `MES_BOM_NOT_ACTIVE`、`MES_COMPONENT_NOT_ENOUGH`
- `FIN_SETTLEMENT_EXCEEDS_BALANCE`、`FIN_SOURCE_ALREADY_RECORDED`
- `COMMON_RATE_LIMITED`（仅网关限流，HTTP 429）
- `DEPENDENCY_UNAVAILABLE`（依赖不可用或查询熔断，HTTP 503）

错误信息可以面向用户简化，但日志必须保留可定位原因的上下文，不得把密码、JWT、数据库连接串或完整事件敏感信息写入日志。

## 11. 数据一致性验收要点

1. 销售确认成功后，订单行数、预占行数和预占流水一一对应，且可用量准确减少。
2. AT 强制回滚后，订单、库存、预占、流水及 outbox 均没有本次业务效果。
3. 同一发货/收货命令重复投递多次，库存只变化一次，结果事件只保留一个有效业务身份。
4. 同一完成事件在 Accounting 重放，应收/应付及 inbox 不产生重复记录。
5. 旧发货/收货失败结果晚于新指令成功结果到达时，不覆盖最终成功状态。
6. 并发核销两张收款请求时，累计金额不能超过原始金额。
7. 生产取消、领料和完工后的在手量、预占量、预占状态和流水满足第 4 节表格。
8. 通过 `information_schema.TABLE_CONSTRAINTS` 验证五个业务 Schema 的自建表没有 `FOREIGN KEY` 约束，且逻辑外键索引齐备；通过 API 写入不存在、类型不匹配或归属错误的目标时整体失败并回滚；演示数据的只读核对 SQL 无孤儿引用或归属异常。
9. 分别模拟 Outbox 发送失败、Broker 成功但状态更新失败、消费异常及 DLQ 原消息重驱，断言 `eventId`、完整信封、`traceId` 和 Outbox 持久化 `traceparent` 列均不变；Binder 实际发送时 wire `traceparent` 的 `spanId` 允许变化，消费端必须恢复同一 `traceId`。命令产生的完成/失败结果则使用新 `eventId` 和相同 `traceId`。
10. 通过 Gateway → Sales → Inventory 的真实 Feign 调用验证合法 `traceparent` 的 `traceId` 全程一致、各操作 `spanId` 有效；无上游上下文时创建根链路，响应和日志的 `traceId` 一致。MQ 消息必须显式恢复链路上下文，非法上下文不得产生业务效果。
11. 同一消费者收到相同 `eventId` 和相同 `payload_hash` 时跳过业务效果并正常确认；收到相同 `eventId` 但不同 `payload_hash` 时返回/记录 `EVENT_ID_PAYLOAD_CONFLICT`，不得覆盖原记录或产生业务效果。
12. 只读完整性 SQL 在五个业务 Schema 上返回 0 个异常行；同一检查同时覆盖同 Schema 和跨 Schema 的逻辑引用与归属。
13. `./scripts/p6-reference-smoke.sh` 以真实认证 API 验证非法引用被拒绝：采购不存在供应商/仓库/产品、生产订单使用 `RAW_MATERIAL` 类型产品、联系人客户不存在、应收/应付结算目标不存在，并断言 HTTP 状态、错误码、匹配请求的 `traceId` 以及相关表行数前后不变。`p6-smoke.sh` 将该脚本排在只读完整性之后、六服务恢复之前，根 smoke 的 P6 摘要包含 `reference=pass`。2026-12-08 根回归中该脚本完成 20 请求、168 断言并全部通过，随后 163 项完整性检查 0 异常；生产负例临时创建 `COMPONENT` 产品和 `ACTIVE` BOM，临时改为 `RAW_MATERIAL` 后在 `finally` 恢复，实际产品为 `COMPONENT`、BOM 为 `ACTIVE`；合法产品和 BOM 历史保留，不物理删除，脚本被强杀后必须检查 `P6REF-PRODUCT-*` 是否仍为 `RAW_MATERIAL` 并手工恢复。完整结果见 `.doc/04-deployment-and-security.md` 第 19 节和 `.doc/06-demo-runbook.md` 第 11 节。
