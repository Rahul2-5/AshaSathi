package com.Rahul.AshaSathi.service;

import com.Rahul.AshaSathi.dto.PatientRequest;
import com.Rahul.AshaSathi.entity.Patient;
import com.Rahul.AshaSathi.entity.User;
import com.Rahul.AshaSathi.repository.PatientRepository;
import com.Rahul.AshaSathi.repository.UserRepository;
import jakarta.persistence.EntityManager;
import jakarta.persistence.PersistenceContext;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import java.io.File;

@Service
@Transactional
public class PatientService {

    private final PatientRepository patientRepository;
    private final UserRepository userRepository;

    @PersistenceContext
    private EntityManager entityManager;

    public PatientService(PatientRepository patientRepository, UserRepository userRepository) {
        this.patientRepository = patientRepository;
        this.userRepository = userRepository;
    }

    public Patient savePatient(PatientRequest request, User user) {
        String clientTempId = request.getClientTempId();
        User owner = user;
        if (clientTempId != null && !clientTempId.isBlank()) {
            // Serialize retries by account in the shared database. A second
            // transaction checks for an existing row after the first commits.
            owner = userRepository.findForUpdateById(user.getId())
                    .orElseThrow(() -> new ResponseStatusException(HttpStatus.UNAUTHORIZED));
            var existing = patientRepository.findAllByClientTempIdAndUserId(clientTempId, user.getId());
            if (existing.size() > 1) {
                // Do not guess which of any pre-existing duplicate records to keep.
                throw new ResponseStatusException(HttpStatus.CONFLICT, "Duplicate patient key needs review");
            }
            if (!existing.isEmpty()) {
                // A delayed create retry must not reapply a stale payload.
                return existing.getFirst();
            }
        }

        Patient patient = new Patient();

        patient.setPatientName(request.getPatientName());
        patient.setAge(request.getAge());
        patient.setDateOfBirth(request.getDateOfBirth());
        patient.setGender(request.getGender());
        patient.setCaste(request.getCaste());
        patient.setIsPregnant(request.getIsPregnant());
        patient.setMonthsOfPregnancy(request.getMonthsOfPregnancy());
        patient.setExpectedDeliveryDate(request.getExpectedDeliveryDate());
        patient.setDeclinedHealthInfo(request.getDeclinedHealthInfo());
        patient.setDiseases(request.getDiseases());
        patient.setAddress(request.getAddress());
        patient.setDescription(request.getDescription());
        patient.setPhoneNumber(request.getPhoneNumber());
        if (request.getPhotoPath() != null) patient.setPhotoPath(request.getPhotoPath());
        if (clientTempId != null && !clientTempId.isBlank()) patient.setClientTempId(clientTempId);
        if (request.getMedicalConditions() != null) patient.setMedicalConditions(request.getMedicalConditions());
        patient.setUser(owner);

        return patientRepository.saveAndFlush(patient);
    }

    public void deletePatient(Long id, Long userId) {
        Patient patient = patientRepository.findByIdAndUserId(id, userId)
                .orElseThrow(() -> new RuntimeException("Patient not found"));

        // Legacy schema compatibility: clear dependent disease rows first if table exists.
        try {
            entityManager.createNativeQuery("DELETE FROM patient_disease WHERE patient_id = :patientId")
                    .setParameter("patientId", id)
                    .executeUpdate();
        } catch (Exception ignored) {
            // No-op: table may not exist in newer schema versions.
        }

        deletePatientFiles(id, patient.getPhotoPath());
        patientRepository.delete(patient);
    }

    private void deletePatientFiles(Long id, String photoPath) {
        if (photoPath == null) return;

        File folder = new File("uploads/patients/" + id);
        if (folder.exists()) {
            File[] files = folder.listFiles();
            if (files != null) {
                for (File file : files) {
                    file.delete();
                }
            }
            folder.delete();
        }
    }

    @Transactional
    public Patient updatePatient(Long id, PatientRequest request, Long userId) {
        Patient patient = patientRepository.findForUpdateByIdAndUserId(id, userId)
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Patient not found"));
        if (request.getExpectedUpdatedAt() == null) {
            throw new ResponseStatusException(HttpStatus.PRECONDITION_REQUIRED, "Current patient version required");
        }
        if (!patient.getUpdatedAt().equals(request.getExpectedUpdatedAt())) {
            throw new PatientWriteConflict(patient);
        }

        patient.setPatientName(request.getPatientName());
        patient.setAge(request.getAge());
        patient.setDateOfBirth(request.getDateOfBirth());
        patient.setGender(request.getGender());
        patient.setCaste(request.getCaste());
        patient.setIsPregnant(request.getIsPregnant());
        patient.setMonthsOfPregnancy(request.getMonthsOfPregnancy());
        patient.setExpectedDeliveryDate(request.getExpectedDeliveryDate());
        patient.setDeclinedHealthInfo(request.getDeclinedHealthInfo());
        if (request.getDiseases() != null) patient.setDiseases(request.getDiseases());
        patient.setAddress(request.getAddress());
        patient.setDescription(request.getDescription());
        patient.setPhoneNumber(request.getPhoneNumber());
        if (request.getMedicalConditions() != null) patient.setMedicalConditions(request.getMedicalConditions());

        return patientRepository.saveAndFlush(patient);
    }

    /** Carries the current, owner-scoped snapshot for the explicit conflict flow. */
    public static final class PatientWriteConflict extends RuntimeException {
        private final Patient current;

        private PatientWriteConflict(Patient current) {
            super("Patient was modified since it was read");
            this.current = current;
        }

        public Patient getCurrent() {
            return current;
        }
    }
}
