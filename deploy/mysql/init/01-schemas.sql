-- MotoERP schemas. Business tables are created only by each service's Flyway
-- migrations; Nacos and Seata tables use their own versioned official SQL.
CREATE DATABASE IF NOT EXISTS `erp_system` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE DATABASE IF NOT EXISTS `erp_sales` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE DATABASE IF NOT EXISTS `erp_purchase` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE DATABASE IF NOT EXISTS `erp_inventory` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE DATABASE IF NOT EXISTS `erp_accounting` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE DATABASE IF NOT EXISTS `erp_nacos` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE DATABASE IF NOT EXISTS `erp_seata` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
