package com.pandrillalabs.WebRTCServer;

import org.springframework.context.annotation.Configuration;
import org.springframework.web.socket.config.annotation.EnableWebSocket;
import org.springframework.web.socket.config.annotation.WebSocketConfigurer;
import org.springframework.web.socket.config.annotation.WebSocketHandlerRegistry;

@Configuration
@EnableWebSocket // Enables WebSocket server support
public class WebSocketConfig implements WebSocketConfigurer {

    private final SignalingHandler signalingHandler;

    // Spring will automatically inject our handler
    public WebSocketConfig(SignalingHandler signalingHandler) {
        this.signalingHandler = signalingHandler;
    }

    @Override
    public void registerWebSocketHandlers(WebSocketHandlerRegistry registry) {
        // Register our signaling handler to the "/signal" endpoint
        // setAllowedOrigins("*") is important for development to allow
        // connections from your Flutter app (which runs on a different port/origin).
        registry.addHandler(signalingHandler, "/signal")
                .setAllowedOrigins("*");
    }
}