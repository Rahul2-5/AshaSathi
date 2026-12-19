
package com.Rahul.AshaSathi.service;

import com.Rahul.AshaSathi.dto.MedicalDocumentDTO;
import com.Rahul.AshaSathi.entity.LabReferenceRange;
import com.Rahul.AshaSathi.entity.LabResult;
import com.Rahul.AshaSathi.entity.MedicalDocument;
import com.Rahul.AshaSathi.entity.Patient;
import com.Rahul.AshaSathi.entity.User;
import com.Rahul.AshaSathi.repository.DrugMasterRepository;
import com.Rahul.AshaSathi.repository.LabReferenceRangeRepository;
import com.Rahul.AshaSathi.repository.MedicalDocumentRepository;
import com.Rahul.AshaSathi.repository.PatientRepository;
import com.Rahul.AshaSathi.repository.UserRepository;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.test.util.ReflectionTestUtils;
import org.springframework.test.web.client.MockRestServiceServer;
import org.springframework.web.client.RestTemplate;
import org.springframework.web.server.ResponseStatusException;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Optional;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.client.match.MockRestRequestMatchers.*;
import static org.springframework.test.web.client.response.MockRestResponseCreators.withSuccess;

class MedicalDocumentContractTest {
    private static final String OWNER = "synthetic-owner@example.invalid";
    private final LabReferenceRangeRepository ranges = mock(LabReferenceRangeRepository.class);
    private final ValidationService validation = new ValidationService(mock(DrugMasterRepository.class), ranges);
    private final MedicalDocumentRepository documents = mock(MedicalDocumentRepository.class);
    private final PatientRepository patients = mock(PatientRepository.class);
    private final UserRepository users = mock(UserRepository.class);
    private final MedicalDocumentService service = new MedicalDocumentService(documents, patients, users, validation);

    @AfterEach
    void clearSecurityContext() {
        SecurityContextHolder.clearContext();
    }

    @Test
    void validatesOnlyComparableLabValues() {
        seedRange();
        assertEquals(Optional.empty(), validation.validateLabResult("Synthetic Lab", "", "fixture-unit", "1 – 10"));
        assertEquals(Optional.empty(), validation.validateLabResult("Synthetic Lab", "unreadable", "fixture-unit", "1 – 10"));
        assertEquals(Optional.empty(), validation.validateLabResult("Synthetic Lab", "<5", "fixture-unit", "1 – 10"));
        assertEquals(Optional.empty(), validation.validateLabResult("Synthetic Lab", "1 2", "fixture-unit", "1 – 10"));
        assertEquals(Optional.empty(), validation.validateLabResult("Synthetic Lab", "5", "other-unit", "1 – 10"));
        assertEquals(Optional.empty(), validation.validateLabResult("Synthetic Lab", "5", null, "1 – 10"));
        assertEquals(Optional.empty(), validation.validateLabResult("Unknown fixture", "5", "fixture-unit", "1 – 10"));
        assertEquals(Optional.empty(), validation.validateLabResult("Synthetic Lab", "5", "fixture-unit", null));
        assertEquals(Optional.empty(), validation.validateLabResult("Synthetic Lab", "5", "fixture-unit", "2–11"));
        assertEquals(Optional.empty(), validation.validateLabResult("Synthetic Lab", "5", "fixture-unit", "1-10 other-unit"));
        assertEquals(Optional.of(LabResult.Severity.NORMAL), validation.validateLabResult("Synthetic Lab", "5", "fixture-unit", "1 – 10"));
        assertEquals(Optional.of(LabResult.Severity.HIGH), validation.validateLabResult("Synthetic Lab", "11", "fixture-unit", "1 – 10"));
        assertEquals(Optional.of(LabResult.Severity.CRITICAL), validation.validateLabResult("Synthetic Lab", "0", "fixture-unit", "1 – 10"));
    }

    @Test
    void returnsUnassessedOnlyToCompatibleClientWithoutHidingOriginal() {
        seedRange();
        var doc = fixtureDocument();
        doc.setProcessingStatus(MedicalDocument.ProcessingStatus.COMPLETED);
        doc.setRawText("synthetic source report");
        doc.setAiSummary("saved synthetic summary");
        doc.setOcrConfidence(0.93);
        var unverified = new LabResult();
        unverified.setTestName("Synthetic Lab");
        unverified.setValue("<5");
        unverified.setUnit("fixture-unit");
        unverified.setSeverity(LabResult.Severity.NORMAL); // existing stored row
        var verified = new LabResult();
        verified.setTestName("Synthetic Lab");
        verified.setValue("5");
        verified.setUnit("fixture-unit");
        verified.setReferenceRange("1 to 10 fixture-unit");
        doc.setLabResults(List.of(unverified, verified));
        var legacy = service.toDocumentResponse(doc, false);
        assertEquals(List.of("NORMAL"), legacy.getLabResults().stream()
                .map(MedicalDocumentDTO.LabResultDTO::getSeverity).toList());
        assertEquals("synthetic source report", legacy.getRawText());
        assertEquals(0.93, legacy.getOcrConfidence());
        assertTrue(legacy.getAiSummary().startsWith("Needs review"));
        assertTrue(legacy.getAiSummary().endsWith("saved synthetic summary"));
        var optedIn = service.toDocumentResponse(doc, true);
        assertEquals(List.of("UNASSESSED", "NORMAL"), optedIn.getLabResults().stream()
                .map(MedicalDocumentDTO.LabResultDTO::getSeverity).toList());
        assertEquals(0.93, optedIn.getOcrConfidence());
        assertEquals("saved synthetic summary", optedIn.getAiSummary());
        assertFalse(optedIn.getOcrReviewRequired());
        assertEquals(LabResult.Severity.NORMAL, unverified.getSeverity());
    }

    @Test
    void usesCanonicalOcrScoreAndOwnerScopedDirectoryContext(@TempDir Path testDir) throws Exception {
        var doc = fixtureDocument();
        doc.setPatientId(13L);
        var file = Files.writeString(testDir.resolve("fixture.txt"), "fabricated input");
        doc.setImagePath(file.toString());
        when(documents.findById(7L)).thenReturn(Optional.of(doc));
        seedUser();
        var patient = new Patient();
        patient.setAge(39);
        patient.setGender("fixture-context");
        when(patients.findByIdAndUserId(13L, 11L)).thenReturn(Optional.of(patient));
        ReflectionTestUtils.setField(service, "ocrServiceUrl", "http://localhost:1");
        var server = MockRestServiceServer.bindTo(
                (RestTemplate) ReflectionTestUtils.getField(service, "restTemplate")).build();
        server.expect(requestTo("http://localhost:1/extract-text"))
                .andRespond(withSuccess("""
                    {"success":true,"raw_text":"fabricated input","confidence":0.6039,
                     "segments":[{"text":"x","confidence":0.99},{"text":"long fixture","confidence":0.60}]}
                    """, MediaType.APPLICATION_JSON));
        server.expect(requestTo("http://localhost:1/parse-and-summarize"))
                .andExpect(jsonPath("$.patient_age").value(39))
                .andExpect(jsonPath("$.patient_gender").value("fixture-context"))
                .andRespond(withSuccess("""
                    {"success":true,"data":{},"summary":"fabricated summary"}
                    """, MediaType.APPLICATION_JSON));
        service.processDocumentAsync(7L);
        server.verify();
        assertEquals(MedicalDocument.ProcessingStatus.COMPLETED, doc.getProcessingStatus());
        assertEquals(0.6039, doc.getOcrConfidence());
        var wire = service.toDocumentResponse(doc, true);
        assertEquals(0.6039, wire.getOcrConfidence());
        assertTrue(wire.getOcrReviewRequired());
    }

    @Test
    void reviewThresholdIsIdenticalForBothClients() {
        var doc = fixtureDocument();
        doc.setProcessingStatus(MedicalDocument.ProcessingStatus.COMPLETED);
        doc.setOcrConfidence(0.7499);
        assertTrue(service.toDocumentResponse(doc, false).getOcrReviewRequired());
        assertTrue(service.toDocumentResponse(doc, true).getOcrReviewRequired());
        doc.setOcrConfidence(0.75);
        assertFalse(service.toDocumentResponse(doc, false).getOcrReviewRequired());
        assertFalse(service.toDocumentResponse(doc, true).getOcrReviewRequired());
        doc.setOcrConfidence(Double.NaN);
        assertTrue(service.toDocumentResponse(doc, true).getOcrReviewRequired());
        assertNull(service.toDocumentResponse(doc, true).getOcrConfidence());
        assertEquals(0.0, service.toDocumentResponse(doc, false).getOcrConfidence());
    }

    @Test
    void refusesAnUnavailableDirectoryRecordBeforeSavingAnAssignment() {
        authenticateOwner();
        var doc = fixtureDocument();
        when(documents.findByIdOwned(7L, OWNER)).thenReturn(Optional.of(doc));
        seedUser();
        var error = assertThrows(ResponseStatusException.class,
                () -> service.assignToPatient(7L, 13L, true));
        assertEquals(HttpStatus.NOT_FOUND, error.getStatusCode());
        verify(patients).findByIdAndUserId(13L, 11L);
        verify(documents, never()).save(any());
        assertNull(doc.getPatientId());
    }

    @Test
    void resolvesDirectoryOwnerBeforeReadingPatientHistory() {
        authenticateOwner();
        seedUser();
        when(patients.findByIdAndUserId(13L, 11L)).thenReturn(Optional.of(new Patient()));
        when(documents.findByPatientIdOwned(13L, OWNER)).thenReturn(List.of(fixtureDocument()));
        assertEquals(7L, service.getDocumentsByPatient(13L, true).getFirst().getId());
        verify(documents).findByPatientIdOwned(13L, OWNER);
    }

    private void seedUser() {
        var user = new User();
        user.setId(11L);
        when(users.findByEmail(OWNER)).thenReturn(Optional.of(user));
    }

    private void seedRange() {
        var range = new LabReferenceRange();
        range.setMinValue(1.0);
        range.setMaxValue(10.0);
        range.setCriticalLow(0.5);
        range.setCriticalHigh(20.0);
        range.setGender("ALL");
        range.setUnit("fixture-unit");
        when(ranges.findByTestNameIgnoreCase("Synthetic Lab")).thenReturn(Optional.of(range));
    }

    private void authenticateOwner() {
        SecurityContextHolder.getContext().setAuthentication(
                UsernamePasswordAuthenticationToken.authenticated(OWNER, "", List.of()));
    }

    private static MedicalDocument fixtureDocument() {
        var doc = new MedicalDocument();
        doc.setId(7L);
        doc.setOwnerEmail(OWNER);
        return doc;
    }
}

