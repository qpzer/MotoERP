import org.apache.rocketmq.client.consumer.DefaultMQPullConsumer;
import org.apache.rocketmq.client.consumer.PullResult;
import org.apache.rocketmq.client.producer.DefaultMQProducer;
import org.apache.rocketmq.client.producer.SendResult;
import org.apache.rocketmq.client.producer.SendStatus;
import org.apache.rocketmq.common.message.Message;
import org.apache.rocketmq.common.message.MessageConst;
import org.apache.rocketmq.common.message.MessageExt;
import org.apache.rocketmq.common.message.MessageQueue;


import java.nio.file.Files;
import java.nio.file.Paths;
import java.util.Set;

public class RocketMqEventTool {
    private static final String NAMESERVER = "rocketmq-nameserver:9876";

    public static void main(String[] args) throws Exception {
        if (args.length < 1) {
            throw new IllegalArgumentException("mode must be send or redrive");
        }
        if ("send".equals(args[0])) {
            send(args);
        } else if ("redrive".equals(args[0])) {
            redrive(args);
        } else {
            throw new IllegalArgumentException("unsupported mode");
        }
    }

    private static void send(String[] args) throws Exception {
        if (args.length != 6) {
            throw new IllegalArgumentException("send topic key eventId traceparent bodyFile");
        }
        byte[] body = Files.readAllBytes(Paths.get(args[5]));
        Message message = new Message(args[1], "MOTO_ERP_REPLAY", args[2], body);
        message.putUserProperty("eventId", args[3]);
        message.putUserProperty("eventType", "REPLAYED_ORIGINAL");
        message.putUserProperty("traceparent", args[4]);
        DefaultMQProducer producer = new DefaultMQProducer("MOTO_ERP_DEMO_EVENT_TOOL");
        producer.setNamesrvAddr(NAMESERVER);
        producer.setSendMsgTimeout(5000);
        producer.setRetryTimesWhenSendFailed(0);
        producer.start();
        try {
            SendResult result = producer.send(message);
            if (result == null || result.getSendStatus() != SendStatus.SEND_OK) {
                throw new IllegalStateException("broker did not return SEND_OK");
            }
            System.out.println("REPLAY_SEND_OK eventId=" + args[3] + " topic=" + args[1]
                    + " bodySha256=" + org.apache.commons.codec.digest.DigestUtils.sha256Hex(body));
        } finally {
            producer.shutdown();
        }
    }

    private static void redrive(String[] args) throws Exception {
        if (args.length != 3) {
            throw new IllegalArgumentException("redrive originalConsumerGroup eventId");
        }
        String originalGroup = args[1];
        String eventId = args[2];
        String dlqTopic = "%DLQ%" + originalGroup;
        DefaultMQPullConsumer consumer = new DefaultMQPullConsumer("MOTO_ERP_DEMO_DLQ_TOOL");
        consumer.setNamesrvAddr(NAMESERVER);
        consumer.start();
        MessageExt found = null;
        try {
            Set<MessageQueue> queues = consumer.fetchSubscribeMessageQueues(dlqTopic);
            for (MessageQueue queue : queues) {
                long offset = consumer.minOffset(queue);
                long maximum = consumer.maxOffset(queue);
                while (offset < maximum && found == null) {
                    PullResult result = consumer.pull(queue, "*", offset, 32);
                    for (MessageExt candidate : result.getMsgFoundList()) {
                        if (eventId.equals(candidate.getUserProperty("eventId"))) {
                            found = candidate;
                            break;
                        }
                    }
                    long next = result.getNextBeginOffset();
                    if (next <= offset) {
                        break;
                    }
                    offset = next;
                }
            }
        } finally {
            consumer.shutdown();
        }
        if (found == null) {
            throw new IllegalArgumentException("eventId is not present in " + dlqTopic);
        }
        String topic = found.getProperty(MessageConst.PROPERTY_RETRY_TOPIC);
        if (topic == null || topic.isEmpty()) {
            topic = found.getProperty(MessageConst.PROPERTY_REAL_TOPIC);
        }
        if (topic == null || topic.isEmpty() || topic.startsWith("%DLQ%") || topic.startsWith("%RETRY%")) {
            throw new IllegalStateException("original topic is absent from DLQ message");
        }
        Message copy = new Message(topic, found.getTags(), found.getKeys(), found.getBody());
        copyUserProperty(found, copy, "traceparent");
        copyUserProperty(found, copy, "eventId");
        copyUserProperty(found, copy, "eventType");
        DefaultMQProducer producer = new DefaultMQProducer("MOTO_ERP_DEMO_EVENT_TOOL");
        producer.setNamesrvAddr(NAMESERVER);
        producer.setSendMsgTimeout(5000);
        producer.setRetryTimesWhenSendFailed(0);
        producer.start();
        try {
            SendResult result = producer.send(copy);
            if (result == null || result.getSendStatus() != SendStatus.SEND_OK) {
                throw new IllegalStateException("broker did not return SEND_OK");
            }
            System.out.println("DLQ_REDRIVE_OK eventId=" + eventId + " topic=" + topic);
        } finally {
            producer.shutdown();
        }
    }

    private static void copyUserProperty(MessageExt source, Message target, String key) {
        String value = source.getUserProperty(key);
        if (value == null || value.isEmpty()) {
            throw new IllegalStateException("DLQ message lacks user property " + key);
        }
        target.putUserProperty(key, value);
    }
}
