package com.motoerp.sales.client;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.sales.client.InventoryClientDtos.ItemView;
import com.motoerp.sales.client.InventoryClientDtos.ReleaseRequest;
import com.motoerp.sales.client.InventoryClientDtos.ReservationRequest;
import com.motoerp.sales.client.InventoryClientDtos.ReservationResponse;
import com.motoerp.sales.client.InventoryClientDtos.WarehouseView;
import org.springframework.cloud.openfeign.FeignClient;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;

@FeignClient(name = "erp-inventory-mes", path = "/internal/inventory",
        configuration = InventoryFeignConfiguration.class)
public interface InventoryClient {

    @GetMapping("/catalog/items/{id}")
    ApiResponse<ItemView> item(@PathVariable("id") long id);

    @GetMapping("/catalog/warehouses/{id}")
    ApiResponse<WarehouseView> warehouse(@PathVariable("id") long id);

    @PostMapping("/reservations")
    ApiResponse<ReservationResponse> reserve(@RequestBody ReservationRequest request);

    @PostMapping("/reservations/release")
    ApiResponse<ReservationResponse> release(@RequestBody ReleaseRequest request);
}
