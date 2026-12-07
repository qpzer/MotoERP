package com.motoerp.purchase.client;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.purchase.client.InventoryClientDtos.ItemView;
import com.motoerp.purchase.client.InventoryClientDtos.WarehouseView;
import org.springframework.cloud.openfeign.FeignClient;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;

@FeignClient(name = "erp-inventory-mes", path = "/internal/inventory",
        configuration = InventoryFeignConfiguration.class)
public interface InventoryClient {

    @GetMapping("/catalog/items/{id}")
    ApiResponse<ItemView> item(@PathVariable("id") long id);

    @GetMapping("/catalog/warehouses/{id}")
    ApiResponse<WarehouseView> warehouse(@PathVariable("id") long id);
}
