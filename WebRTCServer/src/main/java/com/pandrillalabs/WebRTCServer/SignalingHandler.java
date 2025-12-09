package com.pandrillalabs.WebRTCServer;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;
import org.springframework.web.socket.CloseStatus;
import org.springframework.web.socket.TextMessage;
import org.springframework.web.socket.WebSocketSession;
import org.springframework.web.socket.handler.TextWebSocketHandler;

import java.io.IOException;
import java.net.URI;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.stream.Collectors;

/**
 * SignalingHandler
 *
 * - Supports multiple sessions per user (e.g. session=chat, session=video).
 * - Stores sessions in a nested map: sessions[userId][sessionType] = WebSocketSession
 * - Routes messages using "to" and optional "session" fields in payload JSON.
 * - If payload does not specify "session", the message is delivered to all sessions for the recipient.
 */
@Component
public class SignalingHandler extends TextWebSocketHandler {

    private static final Logger logger = LoggerFactory.getLogger(SignalingHandler.class);

    // Outer map: userId -> (sessionType -> WebSocketSession)
    private final Map<String, Map<String, WebSocketSession>> sessions = new ConcurrentHashMap<>();
    private final ObjectMapper objectMapper = new ObjectMapper();

    @Override
    public void afterConnectionEstablished(WebSocketSession session) throws Exception {
        String userId = getQueryParam(session, "userId");
        if (userId == null || userId.isEmpty()) {
            logger.warn("Closing session with missing userId. URI: {}", session.getUri());
            session.close(CloseStatus.BAD_DATA.withReason("userId is required in query parameters."));
            return;
        }

        String sessionType = getQueryParam(session, "session");
        if (sessionType == null || sessionType.isEmpty()) {
            sessionType = "default"; // backward compatibility
        }

        sessions.computeIfAbsent(userId, k -> new ConcurrentHashMap<>())
                .put(sessionType, session);

        logger.info("User connected: {} (type={}, sessionId={})", userId, sessionType, session.getId());
    }

    /**
     * Handle incoming messages and route them to the proper recipient session(s).
     * Expected payload shape (JSON):
     * {
     *   "to": "recipientId",
     *   "session": "video",           // optional: target session type
     *   ... other fields ...
     * }
     */
    @Override
    protected void handleTextMessage(WebSocketSession senderSession, TextMessage message) throws Exception {
        String payload = message.getPayload();
        logger.debug("Received message: {}", payload);

        Map<String, Object> msg;
        try {
            msg = objectMapper.readValue(payload, Map.class);
        } catch (IOException e) {
            logger.error("Invalid JSON payload: {}", payload, e);
            return;
        }

        String recipientId = asString(msg.get("to"));
        String targetSessionType = asString(msg.get("session")); // optional explicit target session in payload

        if (recipientId == null || recipientId.isEmpty()) {
            logger.warn("Message without 'to' field: {}", payload);
            return;
        }

        // Try to find recipient sessions map
        Map<String, WebSocketSession> recipientMap = sessions.get(recipientId);

        if (recipientMap == null || recipientMap.isEmpty()) {
            logger.warn("No sessions found for recipient '{}'. Sender: {}", recipientId, getUserIdFromSession(senderSession));
            // Optionally inform sender back that recipient is offline. Skipping for now.
            return;
        }

        // If message explicitly specified target session type, try to deliver only to that session
        if (targetSessionType != null && !targetSessionType.isEmpty()) {
            WebSocketSession recipientSession = recipientMap.get(targetSessionType);
            if (recipientSession != null && recipientSession.isOpen()) {
                logger.info("Relaying message to user={} session={}", recipientId, targetSessionType);
                sendTextSafe(recipientSession, payload);
            } else {
                logger.warn("No open session for user={} session={}", recipientId, targetSessionType);
            }
            return;
        }

        // No explicit session in payload => deliver to all sessions for recipient
        List<WebSocketSession> openSessions = recipientMap.values().stream()
                .filter(Objects::nonNull)
                .filter(WebSocketSession::isOpen)
                .collect(Collectors.toList());

        if (openSessions.isEmpty()) {
            logger.warn("No open sessions available for recipient {}. Payload: {}", recipientId, payload);
            return;
        }

        // Broadcast to all recipient sessions
        logger.info("Broadcasting message to user={} on {} session(s)", recipientId, openSessions.size());
        for (WebSocketSession recipientSession : openSessions) {
            sendTextSafe(recipientSession, payload);
        }
    }

    @Override
    public void afterConnectionClosed(WebSocketSession session, CloseStatus status) throws Exception {
        String userId = getQueryParam(session, "userId");
        String sessionType = getQueryParam(session, "session");
        if (sessionType == null || sessionType.isEmpty()) {
            sessionType = "default";
        }

        if (userId != null) {
            Map<String, WebSocketSession> userSessions = sessions.get(userId);
            if (userSessions != null) {
                userSessions.remove(sessionType);
                if (userSessions.isEmpty()) {
                    sessions.remove(userId);
                }
            }
            logger.info("User disconnected: {} (type={}, reason={})", userId, sessionType, status);
        } else {
            logger.info("Session closed (unknown user). Reason: {}", status);
        }
    }

    /* ---------------------
     * Helper utilities
     * --------------------- */

    private void sendTextSafe(WebSocketSession session, String payload) {
        try {
            if (session != null && session.isOpen()) {
                session.sendMessage(new TextMessage(payload));
            }
        } catch (IOException e) {
            logger.error("Failed to send message to session {}: {}", session != null ? session.getId() : "null", e.getMessage(), e);
        }
    }

    private String asString(Object o) {
        if (o == null) return null;
        return String.valueOf(o);
    }

    /**
     * Extract a query parameter from the session's URI.
     * Returns null if not found or if URI/query is null.
     */
    private String getQueryParam(WebSocketSession session, String key) {
        if (session == null) return null;
        URI uri = session.getUri();
        if (uri == null) return null;
        String query = uri.getQuery(); // e.g. "userId=user_A&session=video"
        if (query == null || query.isEmpty()) return null;

        // Basic parsing, tolerant of ordering
        for (String part : query.split("&")) {
            int idx = part.indexOf('=');
            if (idx <= 0) continue;
            String k = part.substring(0, idx);
            String v = part.substring(idx + 1);
            if (k.equals(key)) {
                return v;
            }
        }
        return null;
    }

    /**
     * Convenience method used when logging to get the userId of a given session.
     */
    private String getUserIdFromSession(WebSocketSession session) {
        String u = getQueryParam(session, "userId");
        return u != null ? u : "unknown";
    }
}
