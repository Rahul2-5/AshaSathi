package com.Rahul.AshaSathi.entity;

import jakarta.persistence.*;
import lombok.AllArgsConstructor;
import lombok.Data;
import lombok.NoArgsConstructor;
import java.time.LocalDateTime;
import java.util.List;

/**
 * ============================================
 * FAMILY ENTITY
 * ============================================
 * Represents a family unit
 */
@Entity
@Table(
    name = "families",
    uniqueConstraints = @UniqueConstraint(
        name = "uk_family_owner_client_request",
        columnNames = {"owner_email", "client_request_id"}
    )
)
@Data
@NoArgsConstructor
@AllArgsConstructor
@SuppressWarnings("unused") // Lombok @Data generates getters/setters
public class Family {
    
    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;
    
    @Column(nullable = false)
    private String headOfFamily;

    // Email of the authenticated user who registered this family (JWT subject).
    // NULL only for legacy rows created before ownership was introduced.
    @Column(name = "owner_email")
    private String ownerEmail;

    // Stable client-generated key used to make offline retries idempotent.
    @Column(name = "client_request_id")
    private String clientRequestId;
    
    @Column(nullable = false)
    private Integer numberOfMembers;
    
    @Column(nullable = false, columnDefinition = "TEXT")
    private String familyAddress;
    
    @Column(nullable = false)
    private LocalDateTime createdAt = LocalDateTime.now();
    
    @Column(nullable = false)
    private LocalDateTime updatedAt = LocalDateTime.now();
    
    // Relationships
    @OneToMany(mappedBy = "family", cascade = CascadeType.ALL, orphanRemoval = true)
    private List<FamilyPatient> patients;
    
    @PreUpdate
    protected void onUpdate() {
        this.updatedAt = LocalDateTime.now();
    }
}
