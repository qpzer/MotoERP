package com.motoerp.inventory.messaging;

import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.motoerp.common.event.PayloadHasher;
import com.motoerp.inventory.domain.InboxMessage;
import com.motoerp.inventory.mapper.InboxMessageMapper;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.time.ZoneOffset;

@Service
public class InboxService {

    private final InboxMessageMapper inboxMapper;

    public InboxService(InboxMessageMapper inboxMapper) {
        this.inboxMapper = inboxMapper;
    }

    @Transactional
    public boolean process(String consumerName, String eventId, String rawPayload) {
        String payloadHash = PayloadHasher.sha256Canonical(rawPayload);
        InboxMessage existing = findInbox(consumerName, eventId);
        if (existing != null) {
            return handleExisting(existing, payloadHash, consumerName);
        }

        InboxMessage inbox = new InboxMessage();
        inbox.setEventId(eventId);
        inbox.setConsumerName(consumerName);
        inbox.setPayloadHash(payloadHash);
        inbox.setProcessedAt(LocalDateTime.now(ZoneOffset.UTC));
        try {
            inboxMapper.insert(inbox);
        } catch (DuplicateKeyException ex) {
            InboxMessage concurrent = findInbox(consumerName, eventId);
            if (concurrent == null) {
                throw ex;
            }
            return handleExisting(concurrent, payloadHash, consumerName);
        }
        return true;
    }

    private InboxMessage findInbox(String consumerName, String eventId) {
        return inboxMapper.selectOne(Wrappers.<InboxMessage>lambdaQuery()
                .eq(InboxMessage::getConsumerName, consumerName)
                .eq(InboxMessage::getEventId, eventId));
    }

    private boolean handleExisting(InboxMessage existing, String payloadHash, String consumerName) {
        if (existing.getPayloadHash().equals(payloadHash)) {
            return false;
        }
        throw new PayloadConflictException("EVENT_ID_PAYLOAD_CONFLICT eventId=" + existing.getEventId()
                + " consumer=" + consumerName
                + " storedHash=" + existing.getPayloadHash()
                + " incomingHash=" + payloadHash);
    }
}
