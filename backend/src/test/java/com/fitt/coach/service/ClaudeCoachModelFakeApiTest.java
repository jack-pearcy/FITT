package com.fitt.coach.service;

import com.fitt.coach.service.exception.CoachFailedException;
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
import java.util.ArrayList;
import java.util.List;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.assertj.core.api.Assertions.catchThrowable;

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
    private boolean cutFirstReplyShort;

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
            if (cutFirstReplyShort && requestBodies.size() == 1) {
                // A 200 that promises the whole reply and breaks off halfway.
                exchange.sendResponseHeaders(200, body.length);
                exchange.getResponseBody().write(body, 0, body.length / 2);
                exchange.getResponseBody().flush();
                exchange.close();
                return;
            }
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
        ClaudeCoachModel model = new ClaudeCoachModel(properties());

        CoachModel.CoachAnswer answer = model.review("Coach instructions", "Training summary");

        assertThat(answer.text()).isEqualTo("Keep the squat volume, add a rest day.");
        assertThat(requestBodies).hasSize(1);
        assertThat(apiKeys).containsExactly("fake-test-key");
        JsonNode body = JsonMapper.builder().build().readTree(requestBodies.get(0));
        assertThat(body.get("model").asString()).isEqualTo("claude-opus-5-5");
        assertThat(body.get("max_tokens").asLong()).isEqualTo(8000);
        assertThat(body.get("system").toString()).contains("Coach instructions");
        assertThat(body.get("messages")).hasSize(1);
        assertThat(body.get("messages").get(0).get("role").asString()).isEqualTo("user");
        assertThat(body.get("messages").get(0).toString()).contains("Training summary");
        // No tools: the model can only write text, whatever a name asks it to do.
        assertThat(body.has("tools")).isFalse();
        assertThat(body.has("mcp_servers")).isFalse();
        // No user id, no metadata: the privacy rule in CoachService.
        assertThat(body.has("metadata")).isFalse();
    }

    @Test
    void review_logsEveryKindOfTokenAndNoContent(CapturedOutput output) {
        ClaudeCoachModel model = new ClaudeCoachModel(properties());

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
    void review_returnsEveryKindOfTokenAddedUp() {
        ClaudeCoachModel model = new ClaudeCoachModel(properties());

        CoachModel.CoachAnswer answer = model.review("Coach instructions", "Training summary");

        assertThat(answer.tokens()).isEqualTo(1200 + 500 + 2600 + 340);
    }

    // An answer that breaks off on the way back was already billed. Sending the
    // call again would bill a second one that the spend cap never counts.
    @Test
    void review_neverResendsACallWhoseAnswerBrokeOff() {
        cutFirstReplyShort = true;
        ClaudeCoachModel model = new ClaudeCoachModel(properties());

        Throwable thrown = catchThrowable(() -> model.review("Coach instructions", "Training summary"));

        assertThat(requestBodies).hasSize(1);
        assertThat(thrown).isInstanceOf(CoachFailedException.class);
    }

    // The key goes wherever base-url points: only https, or http to this machine.
    @Test
    void baseUrl_httpsOrLoopbackHttpOnly() {
        assertThat(ClaudeCoachModel.checkedBaseUrl("https://api.example.test")).isEqualTo("https://api.example.test");
        assertThat(ClaudeCoachModel.checkedBaseUrl("http://127.0.0.1:8089")).isEqualTo("http://127.0.0.1:8089");
        assertThat(ClaudeCoachModel.checkedBaseUrl("http://localhost:8089")).isEqualTo("http://localhost:8089");
        assertThatThrownBy(() -> ClaudeCoachModel.checkedBaseUrl("http://api.example.test"))
                .isInstanceOf(IllegalStateException.class);
        assertThatThrownBy(() -> ClaudeCoachModel.checkedBaseUrl("ftp://localhost"))
                .isInstanceOf(IllegalStateException.class);
        assertThatThrownBy(() -> ClaudeCoachModel.checkedBaseUrl("not a url"))
                .isInstanceOf(IllegalStateException.class);
    }

    private CoachProperties properties() {
        CoachProperties properties = new CoachProperties();
        properties.setApiKey("fake-test-key");
        properties.setBaseUrl("http://" + server.getAddress().getHostString() + ":" + server.getAddress().getPort());
        return properties;
    }

}
