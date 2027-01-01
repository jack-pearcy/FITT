package com.fitt.shared.dto;

import jakarta.validation.GroupSequence;
import jakarta.validation.groups.Default;

// The order of checks for a request that carries a list: the size of the list, then
// the size of the lists inside its items, then everything else. Each step runs only
// when the one before it passed, so a list of the wrong size gets that one message.
// Use it as @Validated(SizeFirst.class) on the body.
@GroupSequence({SizeFirst.ListSize.class, SizeFirst.InnerListSize.class, Default.class})
public interface SizeFirst {

    interface ListSize {
    }

    interface InnerListSize {
    }
}
