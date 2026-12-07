package com.motoerp.sales.client;

import com.motoerp.common.api.ApiResponse;
import com.motoerp.common.api.BusinessException;
import com.motoerp.sales.client.InventoryClientDtos.ItemView;
import com.motoerp.sales.client.InventoryClientDtos.ReleaseRequest;
import com.motoerp.sales.client.InventoryClientDtos.ReservationRequest;
import com.motoerp.sales.client.InventoryClientDtos.ReservationResponse;
import com.motoerp.sales.client.InventoryClientDtos.WarehouseView;
import feign.FeignException;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;

import java.util.function.Supplier;

@Service
public class InventoryService {

    private final InventoryClient client;

    public InventoryService(InventoryClient client) {
        this.client = client;
    }

    public ItemView requireItem(long itemId) {
        ItemView item = data(call(() -> client.item(itemId)));
        if (!"ACTIVE".equals(item.status())) {
            throw BusinessException.badRequest("产品不存在或已停用");
        }
        return item;
    }

    public WarehouseView requireWarehouse(long warehouseId) {
        WarehouseView warehouse = data(call(() -> client.warehouse(warehouseId)));
        if (!"ACTIVE".equals(warehouse.status())) {
            throw BusinessException.badRequest("仓库不存在或已停用");
        }
        return warehouse;
    }

    public ReservationResponse reserve(ReservationRequest request) {
        return data(call(() -> client.reserve(request)));
    }

    public ReservationResponse release(ReleaseRequest request) {
        return data(call(() -> client.release(request)));
    }

    private <T> T data(ApiResponse<T> response) {
        if (response == null || !"OK".equals(response.code()) || response.data() == null) {
            throw new BusinessException(HttpStatus.SERVICE_UNAVAILABLE, "DEPENDENCY_UNAVAILABLE",
                    "库存服务返回了无效响应，请稍后重试");
        }
        return response.data();
    }

    private <T> T call(Supplier<T> action) {
        try {
            return action.get();
        } catch (BusinessException ex) {
            throw ex;
        } catch (FeignException ex) {
            throw new BusinessException(HttpStatus.SERVICE_UNAVAILABLE, "DEPENDENCY_UNAVAILABLE",
                    "库存服务暂时不可用，请稍后重试");
        }
    }
}
