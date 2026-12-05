-- MotoERP project seed for Seata 2.5.0 DB store.
-- The vgroup_table itself is created by the official Seata 2.5.0 MySQL script.
INSERT IGNORE INTO `vgroup_table` (`vGroup`, `namespace`, `cluster`)
VALUES ('moto-erp-tx-group', 'erp-local', 'default');
