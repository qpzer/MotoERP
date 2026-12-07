package com.motoerp.inventory.controller;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.web.ApiResponses;
import com.motoerp.inventory.api.ItemDtos.ItemResponse;
import com.motoerp.inventory.api.ReservationDtos.ReleaseRequest;
import com.motoerp.inventory.api.ReservationDtos.ReservationResult;
import com.motoerp.inventory.api.ReservationDtos.ReserveRequest;
import com.motoerp.inventory.api.WarehouseDtos.WarehouseResponse;
import com.motoerp.inventory.service.ItemService;
import com.motoerp.inventory.service.ReservationService;
import com.motoerp.inventory.service.WarehouseService;
import jakarta.validation.Valid;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@Validated
@RestController
@RequestMapping("/internal/inventory")
public class InternalInventoryController {

    private final ItemService items;
    private final WarehouseService warehouses;
    private final ReservationService reservations;
    private final ApiResponses responses;

    public InternalInventoryController(ItemService items, WarehouseService warehouses,
                                       ReservationService reservations, ApiResponses responses) {
        this.items = items;
        this.warehouses = warehouses;
        this.reservations = reservations;
        this.responses = responses;
    }

    @GetMapping("/catalog/items/{id}")
    @PreAuthorize("hasAuthority('inventory:item:read')")
    public ResponseEntity<ApiResponse<ItemResponse>> item(@PathVariable long id) {
        return responses.ok(items.get(id));
    }

    @GetMapping("/catalog/warehouses/{id}")
    @PreAuthorize("hasAuthority('inventory:warehouse:read')")
    public ResponseEntity<ApiResponse<WarehouseResponse>> warehouse(@PathVariable long id) {
        return responses.ok(warehouses.get(id));
    }

    @PostMapping("/reservations")
    @PreAuthorize("hasAuthority('sales:order:write')")
    public ResponseEntity<ApiResponse<ReservationResult>> reserve(@Valid @RequestBody ReserveRequest request) {
        return responses.ok(reservations.reserve(request));
    }

    @PostMapping("/reservations/release")
    @PreAuthorize("hasAuthority('sales:order:write')")
    public ResponseEntity<ApiResponse<ReservationResult>> release(@Valid @RequestBody ReleaseRequest request) {
        return responses.ok(reservations.release(request));
    }
}
