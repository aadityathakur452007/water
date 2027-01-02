"""Order DTOs (wire contracts only — never DB models). All money integer paise."""
from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

SkuId = Literal["container"]
PaymentMode = Literal["upi", "cod"]


class OrderItemIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    sku: SkuId
    qty: int = Field(ge=0, le=100)


class OrderIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    items: list[OrderItemIn] = Field(min_length=1, max_length=20)
    e: int = Field(ge=0)
    address_id: str = Field(min_length=1)
    window_start: str = Field(min_length=1)
    quote_hash: str = Field(min_length=1)
    quote_total: int = Field(ge=0)  # client echo; server recomputes, mismatch -> 409
    quote_rate_version: str = Field(min_length=1)
    quote_expires_at: datetime
    payment_mode: PaymentMode = "cod"
    require_otp: bool | None = None

    @model_validator(mode="after")
    def _check_empties_and_minimum(self):
        n = sum(i.qty for i in self.items)
        if n < 1:
            raise ValueError("at least 1 jar required")
        return self

    @field_validator("address_id", "window_start")
    @classmethod
    def _not_blank(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("must not be blank")
        return v


class OrderOut(BaseModel):
    id: str
    user_id: str
    actor_user_id: str | None = None
    address_id: str
    items: list[dict]
    n: int
    e: int
    water_bill: int | None = None
    deposit_due: int | None = None
    cap_charge: int | None = None
    damage_charge_paise: int | None = None
    total: int | None = None
    payment_mode: str | None = None
    payment_status: str | None = None
    state: str
    window_start: str
    window_end: str = ""
    quote_hash: str | None = None
    quote_rate_version: str
    created_at: str
    version: int = 1
    delivery_otp: str | None = None
    delivery_otp_state: str = "none"
    delivery_otp_expires_at: str | None = None
    require_otp: bool | None = None
    failure_reason: str | None = None


class OrderDetailOut(OrderOut):
    delivery_address: dict | None = None
    delivery_otp: str | None = None
    delivery_otp_expires_at: str | None = None
    delivery_otp_state: str = "none"
    delivery_otp_reissue_available: bool = False
    stops_ahead: int | None = None
    tracker: dict = Field(default_factory=dict)  # 4-step tracker + current state
    rider: dict | None = None  # {name, phone, stops_ahead} once assigned; None before
    bill: dict = Field(default_factory=dict)
    events: list[dict] = Field(default_factory=list)


class OrderListOut(BaseModel):
    data: list[OrderOut]
    next_cursor: str | None = None


class CancelIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    reason: str = Field(min_length=1, max_length=500)
    expected_version: int | None = Field(default=None, ge=1)

    @field_validator("reason")
    @classmethod
    def _strip(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("must not be blank")
        return v


class CancelOut(BaseModel):
    order_id: str
    state: str
    bill_total: int
    deposit_reversed: int
    refund: dict | None = None


class RescheduleIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    window_start: str = Field(min_length=1)
    expected_version: int | None = Field(default=None, ge=1)

    @field_validator("window_start")
    @classmethod
    def _strip(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("must not be blank")
        return v


class ConfirmDeliveryIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    received: bool
    cash_paid: bool = True
    notes: str = ""
    reschedule_today: bool = False
