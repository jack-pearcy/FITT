package com.fitt.coach.service;

import com.sun.net.httpserver.HttpServer;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.springframework.boot.test.system.CapturedOutput;
import org.springframework.boot.test.system.OutputCaptureExtension;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

import java.io.IOException;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.List;

import static org.assertj.core.api.Assertions.assertThat;

// The real ClaudeCoachModel and the real Anthropic SDK against a fake API on
// localhost. Nothing leaves the machine and no real key is used: the test sees
// the exact request body the server would send, and answers with a fixed reply
// whose token counts the test chose.
@ExtendWith(OutputCaptureExtension.class)
class ClaudeCoachModelFakeApiTest {

    private static final String REPLY = """
            {"id":"msg_fake","type":"message","role":"assistant","model":"claude-opus-5-5",
             "content":[{"type":"text","text":"Keep the squat volume, add a rest day."}],
             "stop_reason":"end_turn","stop_sequence":null,
             "usage":{"input_tokens":1200,"output_tokens":340,
                      "cache_creation_input_tokens":500,"cache_read_input_tokens":2600}}
            """;

    private final List<String> requestBodies = new ArrayList<>();
    private final List<String> apiKeys = new ArrayList<>();
    private HttpServer server;

    @BeforeEach
    void startFakeApi() throws IOException {
        server = HttpServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 0);
        server.createContext("/v1/messages", exchange -> {
            requestBodies.add(new String(exchange.getRequestBody().readAllBytes(), StandardCharsets.UTF_8));
            // The SDK sends the key as x-api-key or as a bearer token, by version.
            String apiKey = exchange.getRequestHeaders().getFirst("x-api-key");
            String authorization = exchange.getRequestHeaders().getFirst("Authorization");
            if (apiKey == null && authorization != null && authorization.startsWith("Bearer ")) {
                apiKey = authorization.substring("Bearer ".length());
            }
            apiKeys.add(apiKey);
            byte[] body = REPLY.getBytes(StandardCharsets.UTF_8);
            exchange.getResponseHeaders().add("Content-Type", "application/json");
            exchange.sendResponseHeaders(200, body.length);
            try (OutputStream out = exchange.getResponseBody()) {
                out.write(body);
            }
        });
        server.start();
    }

    @AfterEach
    void stopFakeApi() {
        server.stop(0);
    }

    @Test
    void review_sendsOnlyTheInstructionsAndSummary() {
        ClaudeCoachModel model = new ClaudeCoachModel(properties(), spendCap());

        String answer = model.review("Coach instructions", "Training summary");

        assertThat(answer).isEqualTo("Keep the squat volume, add a rest day.");
        assertThat(requestBodies).hasSize(1);
        assertThat(apiKeys).containsExactly("fake-test-key");
        JsonNode body = JsonMapper.builder().build().readTree(requestBodies.get(0));
        assertThat(body.get("model").asString()).isEqualTo("claude-opus-5-5");
        assertThat(body.get("max_tokens").asLong()).isEqualTo(8000);
        assertThat(body.get("system").toString()).contains("Coach instructions");
        assertThat(body.get("messages")).hasSize(1);
        assertThat(body.get("messages").get(0).get("role").asString()).isEqualTo("user");
        assertThat(body.get("messages").get(0).toString()).contains("Training summary");
        // No user id, no metadata: the privacy rule in CoachService.
        assertThat(body.has("metadata")).isFalse();
    }

    @Test
    void review_logsEveryKindOfTokenAndNoContent(CapturedOutput output) {
        ClaudeCoachModel model = new ClaudeCoachModel(properties(), spendCap());

        model.review("Coach instructions", "Training summary");

        assertThat(output.getOut())
                .contains("1200 input")
                .contains("500 cache write")
                .contains("2600 cache read")
                .contains("340 output")
                .doesNotContain("Training summary")
                .doesNotContain("squat volume");
    }

    @Test
    void review_countsEveryKindOfTokenAgainstTheDailyBudget() {
        CoachSpendCap cap = spendCap();
        ClaudeCoachModel model = new ClaudeCoachModel(properties(), cap);

        model.review("Coach instructions", "Training summary");

        assertThat(cap.usedToday()).isEqualTo(1200 + 500 + 2600 + 340);
    }

    private CoachProperties properties() {
        CoachProperties properties = new CoachProperties();
        properties.setApiKey("fake-test-key");
        properties.setBaseUrl("http://" + server.getAddress().getHostString() + ":" + server.getAddress().getPort());
        return properties;
    }

    private static CoachSpendCap spendCap() {
        return new CoachSpendCap(500_000, Clock.fixed(Instant.parse("2026-12-07T12:00:00Z"), ZoneOffset.UTC));
    }
}
