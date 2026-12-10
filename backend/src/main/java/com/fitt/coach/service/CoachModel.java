package com.fitt.coach.service;

// The language model behind the coach, kept behind an interface so the service
// and its tests do not depend on a provider or on the network.
public interface CoachModel {

    // False when no API key is configured. The feature is then off.
    boolean isAvailable();

    // Sends the instructions and the training summary, returns the review text
    // and the tokens it cost. Throws CoachFailedException when the model gives
    // no usable answer.
    CoachAnswer review(String instructions, String trainingSummary);

    // The review text, and every kind of token the call used added up (input,
    // cache write, cache read, output), which CoachService charges to the
    // day's budget.
    record CoachAnswer(String text, long tokens) {
    }
}
