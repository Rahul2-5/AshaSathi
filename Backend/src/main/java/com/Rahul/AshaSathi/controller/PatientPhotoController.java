package com.Rahul.AshaSathi.controller;

import com.Rahul.AshaSathi.entity.User;
import com.Rahul.AshaSathi.repository.UserRepository;
import com.Rahul.AshaSathi.service.PatientPhotoService;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.core.io.Resource;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.multipart.MultipartFile;

import java.io.IOException;
import java.nio.file.Files;

@RestController
@RequestMapping("/api/patients")
@PreAuthorize("isAuthenticated()")
public class PatientPhotoController {

    private final PatientPhotoService patientPhotoService;
    private final UserRepository userRepository;

    public PatientPhotoController(
            PatientPhotoService patientPhotoService,
            UserRepository userRepository
    ) {
        this.patientPhotoService = patientPhotoService;
        this.userRepository = userRepository;
    }

    @PostMapping(
            value = "/{patientId}/photo",
            consumes = MediaType.MULTIPART_FORM_DATA_VALUE
    )
    public ResponseEntity<?> uploadPhoto(
            @PathVariable Long patientId,
            @RequestPart("photo") MultipartFile photo
    ) {
        try {
            if (photo == null || photo.isEmpty()) {
                return ResponseEntity.badRequest().body("Photo file is empty");
            }

            User user = getCurrentUser();
            patientPhotoService.uploadPatientPhoto(patientId, photo, user.getId());
            return ResponseEntity.ok("Photo uploaded successfully");

        } catch (Exception e) {
            return ResponseEntity.badRequest().body(e.getMessage());
        }
    }

    @GetMapping("/{patientId}/photo")
    public ResponseEntity<Resource> getPhoto(@PathVariable Long patientId) {
        try {
            User user = getCurrentUser();
            Resource photo = patientPhotoService.loadPatientPhoto(patientId, user.getId());
            String contentType = Files.probeContentType(photo.getFile().toPath());
            MediaType mediaType = contentType == null
                    ? MediaType.APPLICATION_OCTET_STREAM
                    : MediaType.parseMediaType(contentType);
            return ResponseEntity.ok().contentType(mediaType).body(photo);
        } catch (IOException | RuntimeException e) {
            return ResponseEntity.notFound().build();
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
