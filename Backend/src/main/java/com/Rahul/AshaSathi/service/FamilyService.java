package com.Rahul.AshaSathi.service;

import com.Rahul.AshaSathi.dto.FamilyRegistrationRequest;
import com.Rahul.AshaSathi.dto.FamilyRegistrationResponse;
import com.Rahul.AshaSathi.dto.FamilyDetailsResponseDTO;
import com.Rahul.AshaSathi.dto.FamilyPatientResponseDTO;
import com.Rahul.AshaSathi.entity.Family;
import com.Rahul.AshaSathi.entity.FamilyPatient;
import com.Rahul.AshaSathi.repository.FamilyRepository;
import com.Rahul.AshaSathi.repository.FamilyPatientRepository;
import com.Rahul.AshaSathi.security.CurrentUser;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.core.type.TypeReference;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.interceptor.TransactionAspectSupport;

import java.util.List;
import java.util.Map;
import java.util.Optional;

/**
 * ============================================
 * FAMILY SERVICE
 * ============================================
 * Handles business logic for family registration
 */
@Service
@RequiredArgsConstructor
@Slf4j
public class FamilyService {
    
    private final FamilyRepository familyRepository;
    private final FamilyPatientRepository patientRepository;
    private final ObjectMapper objectMapper;
    
    /**
     * Register a new family with patients
     */
    @Transactional
    public FamilyRegistrationResponse registerFamily(FamilyRegistrationRequest request) {
        final String ownerEmail = CurrentUser.email();
        final String clientRequestId = request.getFamilyInfo().getClientRequestId() == null
                ? ""
                : request.getFamilyInfo().getClientRequestId().trim();

        // A client can retry after a timeout even though the server committed
        // the first request. Return the original result rather than creating a
        // duplicate family and members.
        if (!clientRequestId.isEmpty()) {
            Optional<Family> existing = familyRepository
                    .findByOwnerEmailAndClientRequestId(ownerEmail, clientRequestId);
            if (existing.isPresent()) {
                return successfulRegistration(existing.get(), request.getPatients());
            }
        }

        try {
            log.info("Registering family: {}", request.getFamilyInfo().getHeadOfFamily());
            
            // 1. Create family
            Family family = new Family();
            family.setOwnerEmail(ownerEmail);
            family.setClientRequestId(clientRequestId.isEmpty() ? null : clientRequestId);
            family.setHeadOfFamily(request.getFamilyInfo().getHeadOfFamily());
            family.setNumberOfMembers(request.getFamilyInfo().getNumberOfMembers());
            family.setFamilyAddress(request.getFamilyInfo().getFamilyAddress());
            
            Family savedFamily = familyRepository.save(family);
            log.info("Family created with ID: {}", savedFamily.getId());
            
            // 2. Create patients
            int patientCount = 0;
            if (request.getPatients() != null && !request.getPatients().isEmpty()) {
                for (var patientDto : request.getPatients()) {
                    FamilyPatient patient = new FamilyPatient();
                    patient.setFamily(savedFamily);
                    patient.setPatientName(patientDto.getPatientName());
                    patient.setAge(patientDto.getAge());
                    patient.setDateOfBirth(patientDto.getDateOfBirth());
                    patient.setGender(patientDto.getGender());
                    patient.setCaste(patientDto.getCaste());
                    patient.setAddress(patientDto.getAddress());
                    patient.setPhoneNumber(patientDto.getPhoneNumber());
                    patient.setIsPregnant(patientDto.getIsPregnant() != null ? patientDto.getIsPregnant() : false);
                    patient.setMonthsOfPregnancy(patientDto.getMonthsOfPregnancy());
                    patient.setExpectedDeliveryDate(patientDto.getExpectedDeliveryDate());
                    patient.setPhotoPath(patientDto.getPhotoPath());
                    patient.setDeclinedHealthInfo(patientDto.getDeclinedHealthInfo() != null ? patientDto.getDeclinedHealthInfo() : false);
                    patient.setNotes(patientDto.getNotes());
                    
                    // Serialize diseases map to JSON
                    if (patientDto.getDiseases() != null) {
                        try {
                            String diseasesJson = objectMapper.writeValueAsString(patientDto.getDiseases());
                            patient.setDiseases(diseasesJson);
                        } catch (Exception e) {
                            log.warn("Failed to serialize diseases: {}", e.getMessage());
                            patient.setDiseases("{}");
                        }
                    } else {
                        patient.setDiseases("{}");
                    }
                    
                    patientRepository.save(patient);
                    patientCount++;
                }
            }
            
            log.info("Successfully registered family {} with {} patients", 
                    savedFamily.getId(), patientCount);
            
            return successfulRegistration(savedFamily, patientCount);
                    
        } catch (Exception e) {
            // A unique-key race means another identical request completed just
            // before this one. Resolve it as a successful idempotent retry.
            if (!clientRequestId.isEmpty()) {
                Optional<Family> existing = familyRepository
                        .findByOwnerEmailAndClientRequestId(ownerEmail, clientRequestId);
                if (existing.isPresent()) {
                    return successfulRegistration(existing.get(), request.getPatients());
                }
            }
            TransactionAspectSupport.currentTransactionStatus().setRollbackOnly();
            log.error("Error registering family: {}", e.getMessage(), e);
            return FamilyRegistrationResponse.builder()
                    .message("Unable to register family")
                    .status("ERROR")
                    .build();
        }
    }

    private FamilyRegistrationResponse successfulRegistration(
            Family family,
            List<?> patients
    ) {
        return successfulRegistration(
                family,
                patients == null ? 0 : patients.size()
        );
    }

    private FamilyRegistrationResponse successfulRegistration(
            Family family,
            int patientCount
    ) {
        return FamilyRegistrationResponse.builder()
                .familyId(family.getId())
                .message("Family registered successfully")
                .patientCount(patientCount)
                .status("SUCCESS")
                .build();
    }
    
    // All reads/mutations below are scoped to the authenticated caller so one
    // user can never see or modify another user's families (IDOR protection).
    // A "not found" is thrown for other users' rows to avoid leaking existence.

    /**
     * Get family details by id (only if owned by the caller)
     */
    public Family getFamilyById(Long familyId) {
        return familyRepository.findByIdOwned(familyId, CurrentUser.email())
                .orElseThrow(() -> new RuntimeException("Family not found with id: " + familyId));
    }

    /**
     * Get the caller's families with their members
     */
    @Transactional(readOnly = true)
    public List<FamilyDetailsResponseDTO> getAllFamilies() {
        return familyRepository.findAllOwned(CurrentUser.email())
                .stream()
                .map(this::mapFamilyToDetails)
                .toList();
    }

    /**
     * Get one family details by id (only if owned by the caller)
     */
    @Transactional(readOnly = true)
    public FamilyDetailsResponseDTO getFamilyDetailsById(Long familyId) {
        Family family = familyRepository.findByIdOwned(familyId, CurrentUser.email())
                .orElseThrow(() -> new RuntimeException("Family not found with id: " + familyId));

        return mapFamilyToDetails(family);
    }

    /**
     * Delete a family and all linked members (only if owned by the caller)
     */
    @Transactional
    public void deleteFamilyById(Long familyId) {
        Family family = familyRepository.findByIdOwned(familyId, CurrentUser.email())
                .orElseThrow(() -> new RuntimeException("Family not found with id: " + familyId));

        patientRepository.deleteByFamilyId(family.getId());
        familyRepository.delete(family);
        log.info("Deleted family and members for familyId={}", familyId);
    }

    private FamilyDetailsResponseDTO mapFamilyToDetails(Family family) {
        List<FamilyPatientResponseDTO> patients = patientRepository
                .findByFamilyIdOrderByIdAsc(family.getId())
                .stream()
                .map(this::mapPatientToResponse)
                .toList();

        return FamilyDetailsResponseDTO.builder()
                .id(family.getId())
                .headOfFamily(family.getHeadOfFamily())
                .numberOfMembers(family.getNumberOfMembers())
                .familyAddress(family.getFamilyAddress())
                .patients(patients)
                .build();
    }

    private FamilyPatientResponseDTO mapPatientToResponse(FamilyPatient patient) {
        return FamilyPatientResponseDTO.builder()
                .id(patient.getId())
                .patientName(patient.getPatientName())
                .age(patient.getAge())
                .dateOfBirth(patient.getDateOfBirth())
                .gender(patient.getGender())
                .caste(patient.getCaste())
                .address(patient.getAddress())
                .phoneNumber(patient.getPhoneNumber())
                .isPregnant(patient.getIsPregnant())
                .monthsOfPregnancy(patient.getMonthsOfPregnancy())
                .expectedDeliveryDate(patient.getExpectedDeliveryDate())
                .photoPath(patient.getPhotoPath())
                .diseases(parseDiseasesMap(patient.getDiseases()))
                .declinedHealthInfo(patient.getDeclinedHealthInfo())
                .notes(patient.getNotes())
                .build();
    }

    private Map<String, Boolean> parseDiseasesMap(String diseasesJson) {
        if (diseasesJson == null || diseasesJson.isBlank()) {
            return Map.of();
        }

        try {
            return objectMapper.readValue(diseasesJson, new TypeReference<Map<String, Boolean>>() {});
        } catch (Exception e) {
            log.warn("Failed to parse diseases JSON for family patient: {}", e.getMessage());
            return Map.of();
        }
    }
}
