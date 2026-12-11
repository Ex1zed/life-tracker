from pydantic import BaseModel, EmailStr, Field


class EmailCodeRequest(BaseModel):
    email: EmailStr = Field(description="Email to send the sign-in code to")


class EmailCodeVerify(BaseModel):
    email: EmailStr = Field(description="Email the code was sent to")
    code: str = Field(pattern=r"^\d{6}$", description="6-digit code from the email")


class TokenResponse(BaseModel):
    access_token: str = Field(description="JWT to send as 'Authorization: Bearer <token>'")
    token_type: str = Field(default="bearer", description="Always 'bearer'")


class MessageResponse(BaseModel):
    detail: str = Field(description="Human-readable result message")

class PasswordSignIn(BaseModel):
    username: str = Field(pattern=r"^[a-zA-Z0-9_]{3,32}$")
    password: str = Field(min_length=1, max_length=128)


class PasswordRegister(PasswordSignIn):
    password: str = Field(min_length=12, max_length=128)
    email: EmailStr


class AccountCode(BaseModel):
    code: str = Field(pattern=r"^[0-9]{8}$")


class RecoveryRequest(BaseModel):
    username: str = Field(pattern=r"^[a-zA-Z0-9_]{3,32}$")


class RecoveryComplete(AccountCode, RecoveryRequest):
    password: str = Field(min_length=12, max_length=128)
