from fastapi import FastAPI, Request
from fastapi.exception_handlers import request_validation_exception_handler
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse

from app.routers import auth, health, insights, me, sync

app = FastAPI(title="Life Tracker API", version="0.1.0")

# All endpoints live under /api/v1, as in the spec.
app.include_router(health.router, prefix="/api/v1")
app.include_router(auth.router, prefix="/api/v1")
app.include_router(me.router, prefix="/api/v1")
app.include_router(sync.router, prefix="/api/v1")
app.include_router(insights.router, prefix="/api/v1")

@app.exception_handler(RequestValidationError)
async def safe_validation_error(request: Request, error: RequestValidationError):
    if request.url.path.startswith("/api/v1/auth/password/"):
        # Pydantic error details can echo the original password.
        return JSONResponse(status_code=422, content={"detail": "Invalid account fields"})
    return await request_validation_exception_handler(request, error)
