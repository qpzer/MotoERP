package com.motoerp.inventory.messaging;

public class PayloadConflictException extends RuntimeException {

    public PayloadConflictException(String message) {
        super(message);
    }
}
