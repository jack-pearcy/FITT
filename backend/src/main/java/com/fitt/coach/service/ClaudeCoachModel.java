package com.fitt.coach.service;

import com.anthropic.client.AnthropicClient;
import com.anthropic.client.okhttp.AnthropicOkHttpClient;
import com.anthropic.errors.AnthropicException;
import com.anthropic.errors.AnthropicServiceException;
import com.anthropic.models.messages.Message;
import com.anthropic.models.messages.MessageCreateParams;
import com.anthropic.models.messages.StopReason;
import com.anthropic.models.messages.TextBlock;
import com.anthropic.models.messages.Usage;
import com.fitt.coach.service.exception.CoachFailedException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.stereotype.Component;

import java.net.URI;
import java.time.Duration;
import java.util.stream.Collectors;

// The coach's model, served by Claude through the official Anthropic SDK.
//
// The API key stays on the server: the app talks to this backend and only the
// backend talks to Anthropic. With no key configured no client is built at all.
// The request carries the instructions and the training summary, nothing else:
// no user id and no metadata.
@Component
@EnableConfigurationProperties(CoachProperties.class)
public class ClaudeCoachModel implements CoachModel {

    private static final Logger log = LoggerFactory.getLogger(ClaudeCoachModel.class);

    private final CoachProperties properties;
    private final AnthropicClient client;

    public ClaudeCoachModel(CoachProperties properties) {
        this.properties = properties;
        String apiKey = properties.getApiKey();
        if (apiKey == null || apiKey.isBlank()) {
            this.client = null;
            return;
        }
        AnthropicOkHttpClient.Builder builder = AnthropicOkHttpClient.builder()
                .apiKey(apiKey.strip())
                .timeout(Duration.ofSeconds(properties.getTimeoutSeconds()))
                // No retries: a call whose answer broke off may already be billed,
                // and CoachService reserves the cost of one call. The user asks
                // again instead. OkHttp may still repeat a request the API turned
                // away unanswered (a redirect, or a 503 with Retry-After: 0).
                .maxRetries(0);
        String baseUrl = properties.getBaseUrl();
        if (baseUrl != null && !baseUrl.isBlank()) {
            builder.baseUrl(checkedBaseUrl(baseUrl.strip()));
        }
        this.client = builder.build();
    }

    @Override
    public boolean isAvailable() {
        return client != null;
    }

    @Override
    public CoachAnswer review(String instructions, String trainingSummary) {
        if (client == null) {
            throw new CoachFailedException("The coach has no API key");
        }

        MessageCreateParams params = MessageCreateParams.builder()
                .model(properties.getModel())
                .maxTokens(properties.getMaxTokens())
                .system(instructions)
                .addUserMessage(trainingSummary)
                .build();

        Message message;
        try {
            message = client.messages().create(params);
        } catch (AnthropicServiceException e) {
            // Status only. The request and response bodies are never logged.
            log.warn("Coach request failed with HTTP status {}", e.statusCode());
            throw new CoachFailedException("The coach could not answer right now", e);
        } catch (AnthropicException e) {
            log.warn("Coach request failed without a complete answer: {}", e.getClass().getSimpleName());
            throw new CoachFailedException("The coach could not answer right now", e);
        }

        // Token counts are what a review costs. They say nothing about its content.
        // Every kind is logged, since cache writes and reads are priced apart from
        // plain input, and their sum goes back to CoachService for the budget.
        Usage usage = message.usage();
        long cacheWrite = usage.cacheCreationInputTokens().orElse(0L);
        long cacheRead = usage.cacheReadInputTokens().orElse(0L);
        log.info("Coach review: model {}, {} input, {} cache write, {} cache read, {} output tokens",
                properties.getModel(), usage.inputTokens(), cacheWrite, cacheRead, usage.outputTokens());
        long tokens = usage.inputTokens() + cacheWrite + cacheRead + usage.outputTokens();

        if (message.stopReason().filter(StopReason.REFUSAL::equals).isPresent()) {
            throw new CoachFailedException("The coach declined to answer");
        }

        String text = message.content().stream()
                .flatMap(block -> block.text().stream())
                .map(TextBlock::text)
                .collect(Collectors.joining("\n"))
                .strip();
        if (text.isEmpty()) {
            throw new CoachFailedException("The coach gave an empty answer");
        }
        return new CoachAnswer(text, tokens);
    }

    // The key goes wherever this points, so only https, or plain http to this
    // machine for a test's fake server. Anything else stops the server at start.
    static String checkedBaseUrl(String baseUrl) {
        URI uri;
        try {
            uri = URI.create(baseUrl);
        } catch (IllegalArgumentException e) {
            throw new IllegalStateException("fitt.coach.base-url is not a valid address");
        }
        String scheme = uri.getScheme();
        String host = uri.getHost();
        boolean https = "https".equalsIgnoreCase(scheme) && host != null;
        boolean loopbackHttp = "http".equalsIgnoreCase(scheme)
                && ("localhost".equalsIgnoreCase(host) || "127.0.0.1".equals(host) || "[::1]".equals(host));
        if (!https && !loopbackHttp) {
            throw new IllegalStateException("fitt.coach.base-url must be https, or http to localhost");
        }
        return baseUrl;
    }
}
