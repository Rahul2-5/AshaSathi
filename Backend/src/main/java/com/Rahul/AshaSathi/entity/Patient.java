package com.Rahul.AshaSathi.entity;

import com.fasterxml.jackson.annotation.JsonIgnore;
import com.fasterxml.jackson.annotation.JsonProperty;
import jakarta.persistence.*;
import lombok.Data;
import lombok.NoArgsConstructor;

import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.temporal.ChronoUnit;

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

    public LocalDateTime getUpdatedAt() {
        // Give even imported legacy records a comparable baseline without
        // writing old rows or inventing a recent modification time.
        return updatedAt != null ? updatedAt
                : createdAt != null ? createdAt : LocalDateTime.of(1970, 1, 1, 0, 0);
    }

    @PrePersist
    protected void onCreate() {
        createdAt = LocalDateTime.now().truncatedTo(ChronoUnit.MICROS);
        updatedAt = createdAt;
    }

    @PreUpdate
    protected void onUpdate() {
        // PostgreSQL stores microsecond precision. Send a timestamp that survives
        // a database round trip exactly and advances even within one clock tick.
        LocalDateTime now = LocalDateTime.now().truncatedTo(ChronoUnit.MICROS);
        LocalDateTime next = getUpdatedAt().plus(1, ChronoUnit.MICROS);
        updatedAt = now.isAfter(next) ? now : next;
    }
}
