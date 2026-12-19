package com.Rahul.AshaSathi.service;

import com.Rahul.AshaSathi.dto.MedicalDocumentDTO;
import com.Rahul.AshaSathi.entity.DrugMaster;
import com.Rahul.AshaSathi.entity.LabResult;
import com.Rahul.AshaSathi.entity.LabReferenceRange;
import com.Rahul.AshaSathi.repository.DrugMasterRepository;
import com.Rahul.AshaSathi.repository.LabReferenceRangeRepository;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.util.List;
import java.util.Optional;

/**
 * ValidationService — Phase 6
 *
 * Handles:
 *  1. Drug validation: exact match → fuzzy Levenshtein match against drug_master
 *  2. Lab result validation: compares extracted value against lab_reference_ranges
 *     and assigns NORMAL / LOW / HIGH / CRITICAL severity
 */
@Service
@Slf4j
@RequiredArgsConstructor
public class ValidationService {

    private final DrugMasterRepository drugMasterRepository;
    private final LabReferenceRangeRepository labReferenceRangeRepository;

    // ─── Drug Validation ────────────────────────────────────────────────────

    public record DrugValidationResult(boolean verified, String matchedName, int matchScore) {}

    /**
     * Validates a medicine name against the drug_master table.
     * Pipeline: exact match → normalized exact match → combined fuzzy+token score.
     * Threshold: score >= 85 → verified, score 70–84 → flagged for review, < 70 → unknown.
     */
    public DrugValidationResult validateDrug(String extractedName) {
        if (extractedName == null || extractedName.isBlank()) {
            return new DrugValidationResult(false, null, 0);
        }

        String raw = extractedName.trim();

        // 1. Exact match on raw OCR text
        Optional<DrugMaster> exactMatch = drugMasterRepository.findByDrugNameIgnoreCase(raw);
        if (exactMatch.isPresent()) {
            log.debug("Drug '{}' → exact match", raw);
            return new DrugValidationResult(true, exactMatch.get().getDrugName(), 100);
        }

        // 2. Normalize: strip "Tab.", "Cap.", "Inj." prefixes and dosage suffixes
        //    e.g. "Tab. Metformin 500mg" → "metformin"
        String normalized = normalizeDrugName(raw);
        if (!normalized.equalsIgnoreCase(raw)) {
            exactMatch = drugMasterRepository.findByDrugNameIgnoreCase(normalized);
            if (exactMatch.isPresent()) {
                log.debug("Drug '{}' → normalized exact match: '{}'", raw, exactMatch.get().getDrugName());
                return new DrugValidationResult(true, exactMatch.get().getDrugName(), 100);
            }
        }

        // 3. Fuzzy match using combined Levenshtein + token-intersection scoring
        List<DrugMaster> allDrugs = drugMasterRepository.findAllActiveDrugs();
        String bestMatch = null;
        int bestScore = 0;

        for (DrugMaster drug : allDrugs) {
            int score = combinedScore(normalized, drug.getDrugName().toLowerCase());
            if (score > bestScore) {
                bestScore = score;
                bestMatch = drug.getDrugName();
            }
        }

        log.debug("Drug '{}' (normalized: '{}') → best match: '{}' (score: {})", raw, normalized, bestMatch, bestScore);

        if (bestScore >= 85) {
            return new DrugValidationResult(true, bestMatch, bestScore);
        } else if (bestScore >= 70) {
            return new DrugValidationResult(false, bestMatch, bestScore);
        } else {
            return new DrugValidationResult(false, null, bestScore);
        }
    }

    /**
     * Strips prescription form prefixes ("Tab.", "Cap.", "Inj.", etc.) and
     * trailing dosage suffixes ("500mg", "2.5ml", etc.) so matching works on
     * the bare molecule name.
     */
    private String normalizeDrugName(String name) {
        String result = name.toLowerCase().trim();
        // Strip leading form prefixes
        result = result.replaceAll("^(tab\\.?|cap\\.?|caps\\.?|inj\\.?|syp\\.?|syr\\.?|susp\\.?|oint\\.?|cream|drops?|gel|patch)\\s+", "");
        // Strip trailing dosage (e.g. "500mg", "5 mg", "2.5ml", "10 iu", "1000 units")
        result = result.replaceAll("\\s+\\d+\\.?\\d*\\s*(mg|mcg|ml|g\\b|iu|units?).*$", "").trim();
        return result;
    }

    /**
     * Combines Levenshtein similarity with a token-intersection score.
     * Token scoring catches cases where the molecule name is one token inside
     * a longer string (e.g. "amoxicillin clavulanate" matching "amoxicillin").
     */
    private int combinedScore(String input, String dbDrug) {
        int levenScore = levenshteinSimilarityScore(input, dbDrug);

        // Substring containment: proportional to how much of the shorter string is matched
        if (dbDrug.contains(input) || input.contains(dbDrug)) {
            int shorter = Math.min(input.length(), dbDrug.length());
            int longer  = Math.max(input.length(), dbDrug.length());
            int containScore = (int) Math.round(100.0 * shorter / longer);
            levenScore = Math.max(levenScore, containScore);
        }

        // Token-level: best Levenshtein score across individual word pairs
        String[] inputTokens = input.split("[\\s,+/-]+");
        String[] dbTokens    = dbDrug.split("[\\s,+/-]+");
        int tokenScore = 0;
        for (String it : inputTokens) {
            if (it.length() < 4) continue; // skip short/noise tokens
            for (String dt : dbTokens) {
                if (dt.length() < 4) continue;
                int ts = levenshteinSimilarityScore(it, dt);
                if (ts > tokenScore) tokenScore = ts;
            }
        }
        // Token match alone is slightly discounted (not as reliable as full-name match)
        return Math.max(levenScore, (int)(tokenScore * 0.95));
    }

    // ─── Lab Validation ─────────────────────────────────────────────────────

    private static final String DECIMAL_TEXT = "[+-]?(?:[0-9]+(?:\\.[0-9]+)?|\\.[0-9]+)";
    private static final java.util.regex.Pattern DECIMAL = java.util.regex.Pattern.compile(DECIMAL_TEXT);
    private static final java.util.regex.Pattern PRINTED_RANGE = java.util.regex.Pattern.compile(
            "(" + DECIMAL_TEXT + ")\\s*(?:-|–|—|to)\\s*(" + DECIMAL_TEXT + ")(?:\\s+(.+))?",
            java.util.regex.Pattern.CASE_INSENSITIVE);

    /**
     * An absent result means the value could not be compared, not that it is normal.
     * Do not remove qualifiers, units or stray OCR fragments from the value.
     */
    public Optional<LabResult.Severity> validateLabResult(
            String testName, String rawValue, String unit, String reportedRange) {
        if (testName == null || testName.isBlank() || rawValue == null || reportedRange == null
                || !DECIMAL.matcher(rawValue.trim()).matches()) {
            return Optional.empty();
        }

        double value = Double.parseDouble(rawValue.trim());
        if (!Double.isFinite(value)) {
            return Optional.empty();
        }

        var reference = labReferenceRangeRepository.findByTestNameIgnoreCase(testName.trim());
        if (reference.isEmpty()) {
            return Optional.empty();
        }

        LabReferenceRange range = reference.get();
        String expectedUnit = normalizeLabUnit(range.getUnit());
        if (expectedUnit.isEmpty() || !expectedUnit.equals(normalizeLabUnit(unit))
                || (range.getGender() != null && !range.getGender().isBlank()
                    && !"ALL".equalsIgnoreCase(range.getGender().trim()))) {
            return Optional.empty();
        }

        Double min = range.getMinValue();
        Double max = range.getMaxValue();
        Double criticalLow = range.getCriticalLow();
        Double criticalHigh = range.getCriticalHigh();
        if (min == null || max == null || !Double.isFinite(min) || !Double.isFinite(max) || min > max
                || (criticalLow != null && (!Double.isFinite(criticalLow) || criticalLow > min))
                || (criticalHigh != null && (!Double.isFinite(criticalHigh) || criticalHigh < max))) {
            return Optional.empty();
        }

        // The extracted printed interval is not trusted as a substitute for a
        // reference, but a contradiction (or missing/unclear interval) must
        // prevent the app from confidently classifying the result.
        var printed = PRINTED_RANGE.matcher(reportedRange.strip());
        if (!printed.matches() || Double.parseDouble(printed.group(1)) != min
                || Double.parseDouble(printed.group(2)) != max
                || (printed.group(3) != null && !expectedUnit.equals(normalizeLabUnit(printed.group(3))))) {
            return Optional.empty();
        }

        if ((criticalLow != null && value < criticalLow) || (criticalHigh != null && value > criticalHigh)) {
            return Optional.of(LabResult.Severity.CRITICAL);
        }
        if (value < min) return Optional.of(LabResult.Severity.LOW);
        if (value > max) return Optional.of(LabResult.Severity.HIGH);
        return Optional.of(LabResult.Severity.NORMAL);
    }

    private static String normalizeLabUnit(String value) {
        return value == null ? "" : value.strip().replace('μ', 'µ');
    }

    // ─── Levenshtein Similarity Algorithm ───────────────────────────────────

    /**
     * Returns a 0-100 similarity score between two strings using Levenshtein distance.
     * 100 = identical strings, 0 = completely different.
     */
    private int levenshteinSimilarityScore(String a, String b) {
        int distance = levenshteinDistance(a, b);
        int maxLen = Math.max(a.length(), b.length());
        if (maxLen == 0) return 100;
        return (int) Math.round(100.0 * (1.0 - (double) distance / maxLen));
    }

    private int levenshteinDistance(String a, String b) {
        int m = a.length(), n = b.length();
        int[][] dp = new int[m + 1][n + 1];

        for (int i = 0; i <= m; i++) dp[i][0] = i;
        for (int j = 0; j <= n; j++) dp[0][j] = j;

        for (int i = 1; i <= m; i++) {
            for (int j = 1; j <= n; j++) {
                if (a.charAt(i - 1) == b.charAt(j - 1)) {
                    dp[i][j] = dp[i - 1][j - 1];
                } else {
                    dp[i][j] = 1 + Math.min(dp[i - 1][j - 1], Math.min(dp[i - 1][j], dp[i][j - 1]));
                }
            }
        }
        return dp[m][n];
    }
}
