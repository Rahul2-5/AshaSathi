package com.Rahul.AshaSathi.dto;

import lombok.Data;

import java.time.LocalDate;
import java.time.LocalDateTime;

@Data
public class PatientRequest {
    private String patientName;
    private Integer age;
    private LocalDate dateOfBirth;
    private String gender;
    private String caste;
    private Boolean isPregnant;
    private Integer monthsOfPregnancy;
    private LocalDate expectedDeliveryDate;
    private Boolean declinedHealthInfo;
    private String diseases;
    private String address;
    private String description;
    private String phoneNumber;
    private String photoPath;
    private String clientTempId;
    private String medicalConditions;
    private LocalDateTime expectedUpdatedAt;
}
