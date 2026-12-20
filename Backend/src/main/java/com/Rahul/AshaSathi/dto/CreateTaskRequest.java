package com.Rahul.AshaSathi.dto;

import com.fasterxml.jackson.annotation.JsonIgnoreProperties;

/** Only writable task fields accepted when creating a new task. */
@JsonIgnoreProperties(ignoreUnknown = true)
public record CreateTaskRequest(String title, String description, String status) {}
