import os
import shutil
import uuid
import logging
import secrets
from fastapi import FastAPI, UploadFile, File, HTTPException, Depends, Header
from fastapi.middleware.cors import CORSMiddleware

from services.ocr_service import OCRService
from services.gemini_service import GeminiService
from services.confidence_service import ConfidenceService
from models.response_models import (
    OCRExtractionResponse,
    ParseTextRequest,
    GeminiParseAndSummarizeRequest,
    ParseTextResponse,
    GeminiParseResponse,
    MedicalDataExtraction,
)

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s — %(message)s",
)
logger = logging.getLogger("main")

app = FastAPI(
    title="Asha Sathi — OCR & Medical Parsing Service",
    version="2.0.0",
    description="PaddleOCR extraction + Gemini 2.5 Flash medical data parsing",
)

# ── CORS ──────────────────────────────────────────────────────────────────────
# This service is only called server-to-server by the Spring Boot backend, so we
# do not need to allow browser origins at all. Restrict to an explicit allowlist
# (comma-separated OCR_ALLOWED_ORIGINS env var) instead of "*", and never combine
# a wildcard with allow_credentials (which browsers reject and is unsafe).
_allowed_origins = [
    o.strip()
    for o in os.environ.get("OCR_ALLOWED_ORIGINS", "").split(",")
    if o.strip()
]
app.add_middleware(
    CORSMiddleware,
    allow_origins=_allowed_origins,
    allow_credentials=False,
    allow_methods=["POST", "GET"],
    allow_headers=["*"],
)

UPLOAD_DIR = "uploads"
os.makedirs(UPLOAD_DIR, exist_ok=True)


# ── Shared-secret auth ─────────────────────────────────────────────────────────
# This service is only called server-to-server by the Spring Boot backend. We
# require every processing endpoint to present a shared secret in the X-API-Key
# header, matching the OCR_API_KEY env var. If OCR_API_KEY is unset we log a loud
# warning and leave the service open (local-dev convenience) — but a deployment
# MUST set it so the service cannot be abused by anyone who can reach the port.
_OCR_API_KEY = os.environ.get("OCR_API_KEY", "").strip()
if not _OCR_API_KEY:
    logger.warning(
        "OCR_API_KEY is not set — the OCR service is UNAUTHENTICATED. "
        "Set OCR_API_KEY (and send it as X-API-Key from the backend) before deploying."
    )


async def require_api_key(x_api_key: str = Header(default="")):
    """FastAPI dependency enforcing the shared secret when one is configured."""
    if not _OCR_API_KEY:
        return
    if not x_api_key or not secrets.compare_digest(x_api_key, _OCR_API_KEY):
        raise HTTPException(status_code=401, detail="Invalid or missing API key.")

# ── Singleton service instances ───────────────────────────────────────────────
ocr_service = OCRService()
gemini_service = GeminiService()
confidence_service = ConfidenceService()


# ── Startup ───────────────────────────────────────────────────────────────────

@app.on_event("startup")
async def startup_event():
    """
    Warm up both singletons at startup:
    - PaddleOCR loads its models into memory
    - GeminiService loads and caches prompt files
    """
    logger.info("Starting up OCR & Gemini services...")
    ocr_service.initialize()
    gemini_service.initialize()
    logger.info("All services ready.")


# ── Health ────────────────────────────────────────────────────────────────────

@app.get("/health")
async def health_check():
    """Health check endpoint for load balancers and monitoring."""
    ocr_ready = ocr_service.ocr is not None
    gemini_ready = gemini_service._initialized
    return {
        "status": "healthy" if (ocr_ready and gemini_ready) else "initializing",
        "ocr_model_loaded": ocr_ready,
        "gemini_ready": gemini_ready,
        "version": "2.0.0",
    }


# ── OCR Endpoint ──────────────────────────────────────────────────────────────

@app.post("/extract-text", response_model=OCRExtractionResponse)
async def extract_text(file: UploadFile = File(...), _: None = Depends(require_api_key)):
    """
    Receive an image file, run PaddleOCR, return extracted text with
    per-line confidence scores and an aggregate document confidence score.

    Supported formats: jpg, jpeg, png, bmp, webp
    Target processing time: < 3 seconds for standard prescriptions
    """
    allowed_extensions = {".jpg", ".jpeg", ".png", ".bmp", ".webp"}
    _, ext = os.path.splitext((file.filename or "").lower())
    if ext not in allowed_extensions:
        raise HTTPException(
            status_code=400,
            detail=f"Unsupported image format '{ext}'. Allowed: {allowed_extensions}",
        )

    temp_path = os.path.join(UPLOAD_DIR, f"{uuid.uuid4()}{ext}")
    try:
        with open(temp_path, "wb") as buf:
            shutil.copyfileobj(file.file, buf)

        result = ocr_service.extract_text(temp_path)

        if os.path.exists(temp_path):
            os.remove(temp_path)

        if not result["success"]:
            raise HTTPException(
                status_code=500,
                detail=result.get("error", "OCR processing failed"),
            )

        # Annotate per-line confidence levels
        annotated_segments = confidence_service.annotate_segments(result["segments"])
        aggregate_confidence = confidence_service.aggregate_score(annotated_segments)

        return OCRExtractionResponse(
            success=True,
            raw_text=result["raw_text"],
            confidence=aggregate_confidence,
            segments=annotated_segments,
            processing_time_ms=result["processing_time_ms"],
        )

    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"OCR endpoint error: {e}", exc_info=True)
        if os.path.exists(temp_path):
            try:
                os.remove(temp_path)
            except Exception:
                pass
        raise HTTPException(status_code=500, detail=f"Internal service error: {e}")


# ── Gemini Parse Endpoint ─────────────────────────────────────────────────────

@app.post("/parse-text", response_model=ParseTextResponse)
async def parse_text(request: ParseTextRequest, _: None = Depends(require_api_key)):
    """
    Accept OCR-extracted text, send to Gemini 2.5 Flash, and return
    a structured medical JSON object.

    This endpoint replaces the previous Ollama/Llama 3.1 integration.
    """
    if not request.raw_text.strip():
        raise HTTPException(status_code=400, detail="OCR text cannot be empty.")

    try:
        extracted = await gemini_service.extract_medical_data(request.raw_text)

        data = MedicalDataExtraction(
            diagnosis=extracted.get("diagnosis"),
            follow_up_date=extracted.get("follow_up_date"),
            medicines=extracted.get("medicines", []),
            lab_tests=extracted.get("lab_tests", []),
            notes=extracted.get("notes"),
        )

        return ParseTextResponse(success=True, data=data)

    except RuntimeError as e:
        # Gemini API errors (key missing, rate limit exhausted, etc.)
        logger.error(f"Gemini service error: {e}")
        raise HTTPException(status_code=503, detail=str(e))
    except Exception as e:
        logger.error(f"Parse endpoint error: {e}", exc_info=True)
        raise HTTPException(status_code=500, detail=f"Parser error: {e}")


# ── Gemini Full Pipeline Endpoint (OCR + Parse + Summary) ─────────────────────

@app.post("/parse-and-summarize", response_model=GeminiParseResponse)
async def parse_and_summarize(
    request: GeminiParseAndSummarizeRequest, _: None = Depends(require_api_key)
):
    """
    Extended endpoint: extract medical data AND generate an AI clinical summary
    and ASHA worker action items — all in a single Gemini call.
    Accepts optional patient_age and patient_gender for context-aware summaries.
    Used by Spring Boot's async processing pipeline.
    """
    if not request.raw_text.strip():
        raise HTTPException(status_code=400, detail="OCR text cannot be empty.")

    try:
        extracted, summary, asha_actions = await gemini_service.extract_and_summarize(
            request.raw_text,
            patient_age=request.patient_age,
            patient_gender=request.patient_gender,
        )

        data = MedicalDataExtraction(
            document_type=extracted.get("document_type"),
            diagnosis=extracted.get("diagnosis"),
            doctor_name=extracted.get("doctor_name"),
            hospital_name=extracted.get("hospital_name"),
            follow_up_date=extracted.get("follow_up_date"),
            medicines=extracted.get("medicines", []),
            lab_tests=extracted.get("lab_tests", []),
            notes=extracted.get("notes"),
        )

        return GeminiParseResponse(
            success=True,
            data=data,
            summary=summary,
            asha_actions=asha_actions,
        )

    except RuntimeError as e:
        logger.error(f"Gemini service error: {e}")
        raise HTTPException(status_code=503, detail=str(e))
    except Exception as e:
        logger.error(f"Parse-and-summarize error: {e}", exc_info=True)
        raise HTTPException(status_code=500, detail=f"Pipeline error: {e}")


# ── Entry point ───────────────────────────────────────────────────────────────
# IMPORTANT: The Spring Boot backend calls this service at http://localhost:8001
# (see `ocr.service.url` in application.properties). Pinning the port here ensures
# `python main.py` always binds 8001 and never the uvicorn default of 8000, which
# would make the OCR call fail and the document pipeline abort before generating
# the AI summary.
if __name__ == "__main__":
    import uvicorn

    port = int(os.environ.get("OCR_SERVICE_PORT", "8001"))
    uvicorn.run("main:app", host="0.0.0.0", port=port, reload=False)
