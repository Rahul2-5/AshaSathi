package com.Rahul.AshaSathi.dto;

import com.fasterxml.jackson.annotation.JsonInclude;
import lombok.AllArgsConstructor;
import lombok.Data;

@Data
@AllArgsConstructor
public class TaskResponse {
    private Long id;
    private String title;
    private String description;
    private String status;
    private String createdDate;
    @JsonInclude(JsonInclude.Include.NON_NULL)
    private String clientRequestId;
}
