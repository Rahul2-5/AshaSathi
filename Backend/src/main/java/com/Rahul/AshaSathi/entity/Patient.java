package com.Rahul.AshaSathi.entity;

import com.fasterxml.jackson.annotation.JsonIgnore;
import com.fasterxml.jackson.annotation.JsonProperty;
import jakarta.persistence.*;
import lombok.Data;
import lombok.NoArgsConstructor;

import java.time.LocalDate;
import java.time.LocalDateTime;

@Entity
@Table(name = "patients")
@Data
@NoArgsConstructor
public class Patient {

    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(nullable = false)
    private String patientName;

    private Integer age;

    private LocalDate dateOfBirth;

    private String gender;

    private String address;

    @Column(columnDefinition = "TEXT")
    private String description;

    @Column(length = 15)
    private String phoneNumber;

    @Column(name = "photo_path")
    private String photoPath;

    @Column(name = "client_temp_id")
    @JsonProperty("uuid")
    private String clientTempId;

    @Column(length = 50)
    private String caste;

    @Column(name = "is_pregnant")
    private Boolean isPregnant = false;

    @Column(name = "months_of_pregnancy")
    private Integer monthsOfPregnancy;

    @Column(name = "expected_delivery_date")
    private LocalDate expectedDeliveryDate;

    private Boolean declinedHealthInfo;

    @Column(columnDefinition = "TEXT")
    private String diseases;

    @Column(columnDefinition = "TEXT")
    private String medicalConditions;

    // Never serialize the owning user (avoids leaking password hash/email chain).
    @ManyToOne(fetch = FetchType.LAZY)
    @JoinColumn(name = "user_id")
    @JsonIgnore
    private User user;

    private LocalDateTime createdAt;
    private LocalDateTime updatedAt;

    @PrePersist
    protected void onCreate() {
        createdAt = LocalDateTime.now();
        updatedAt = LocalDateTime.now();
    }

    @PreUpdate
    protected void onUpdate() {
        updatedAt = LocalDateTime.now();
    }
}
