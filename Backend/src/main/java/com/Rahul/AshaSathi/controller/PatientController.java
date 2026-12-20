package com.Rahul.AshaSathi.controller;

import com.Rahul.AshaSathi.dto.PatientRequest;
import com.Rahul.AshaSathi.entity.Patient;
import com.Rahul.AshaSathi.entity.User;
import com.Rahul.AshaSathi.repository.PatientRepository;
import com.Rahul.AshaSathi.repository.UserRepository;
import com.Rahul.AshaSathi.service.PatientService;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.*;

import java.util.List;

@RestController
@RequestMapping("/api/patients")
@PreAuthorize("isAuthenticated()")
public class PatientController {

    public static final String WRITE_VERSION_HEADER = "X-AshaSathi-Patient-Write-Version";

    private final PatientService patientService;
    private final PatientRepository patientRepository;
    private final UserRepository userRepository;

    public PatientController(
            PatientService patientService,
            PatientRepository patientRepository,
            UserRepository userRepository
    ) {
        this.patientService = patientService;
        this.patientRepository = patientRepository;
        this.userRepository = userRepository;
    }

    @PostMapping
    public ResponseEntity<Patient> createPatient(@RequestBody PatientRequest request) {
        User user = getCurrentUser();
        Patient savedPatient = patientService.savePatient(request, user);
        return ResponseEntity.ok().header(WRITE_VERSION_HEADER, "1").body(savedPatient);
    }

    @GetMapping("/recent")
    public ResponseEntity<List<Patient>> getRecentPatients() {
        User user = getCurrentUser();
        List<Patient> patients = patientRepository
                .findTop5ByUserIdOrderByUpdatedAtDesc(user.getId());
        return ResponseEntity.ok().header(WRITE_VERSION_HEADER, "1").body(patients);
    }

    @GetMapping
    public ResponseEntity<List<Patient>> getAllPatients() {
        User user = getCurrentUser();
        return ResponseEntity.ok().header(WRITE_VERSION_HEADER, "1")
                .body(patientRepository.findByUserId(user.getId()));
    }

    @PutMapping("/{id}")
    public ResponseEntity<Patient> updatePatient(
            @PathVariable Long id,
            @RequestBody PatientRequest request
    ) {
        User user = getCurrentUser();
        try {
            return ResponseEntity.ok().header(WRITE_VERSION_HEADER, "1")
                    .body(patientService.updatePatient(id, request, user.getId()));
        } catch (PatientService.PatientWriteConflict conflict) {
            return ResponseEntity.status(HttpStatus.CONFLICT).header(WRITE_VERSION_HEADER, "1")
                    .body(conflict.getCurrent());
        }
    }

    @DeleteMapping("/{id}")
    public ResponseEntity<Void> deletePatient(@PathVariable Long id) {
        try {
            User user = getCurrentUser();
            patientService.deletePatient(id, user.getId());
            return ResponseEntity.noContent().build();
        } catch (RuntimeException e) {
            if (e.getMessage() != null && e.getMessage().contains("Patient not found")) {
                return ResponseEntity.notFound().build();
            }
            return ResponseEntity.status(HttpStatus.CONFLICT).build();
        }
    }

    private User getCurrentUser() {
        Authentication auth =
                SecurityContextHolder.getContext().getAuthentication();

        if (auth == null || auth.getPrincipal() == null) {
            throw new RuntimeException("Unauthenticated request");
        }

        String email = auth.getPrincipal().toString();
        return userRepository.findByEmail(email)
                .orElseThrow(() -> new RuntimeException("User not found"));
    }
}
