package com.Rahul.AshaSathi.dto;

import com.Rahul.AshaSathi.entity.Task;
import com.fasterxml.jackson.annotation.JsonInclude;

/** Backwards-compatible task fields plus the receipt for a version-aware client. */
@JsonInclude(JsonInclude.Include.NON_NULL)
public record TaskCreationResponse(
        Long id, String title, String description, String status, String createdDate,
        String clientRequestId, Boolean deleted
) {
    public static TaskCreationResponse existing(Task task, String requestId) {
        return new TaskCreationResponse(task.getId(), task.getTitle(), task.getDescription(),
                task.getStatus(), task.getCreatedDate(), requestId, null);
    }

    public static TaskCreationResponse deleted(Long id, String requestId) {
        return new TaskCreationResponse(id, null, null, null, null, requestId, true);
    }
}
