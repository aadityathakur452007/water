"""Catalog + quote DTOs (wire contracts only — never DB models). All money integer paise."""
from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

SkuId = Literal["container"]


class SkuOut(BaseModel):
    id: SkuId
    price_paise: int = Field(ge=0)


class CatalogOut(BaseModel):
    skus: list[SkuOut]
    deposit_per_jar: int = Field(ge=0)
    cap_charge: int = Field(ge=0)
    hours: str = ""
    holidays: list[str] = Field(default_factory=list)
    serviceable: bool = True
    zone_matched: bool | None = None
    container_title: str = "20L Water Container"
    container_subtitle: str = "Sealed IS:10500 pure drinking water"
    offer_badge: str = ""
    banner: dict | None = None


class QuoteItemIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    sku: SkuId
    qty: int = Field(ge=0, le=100)


class QuoteIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    items: list[QuoteItemIn] = Field(min_length=1, max_length=20)
    e: int = Field(ge=0)
    address_id: str = Field(min_length=1)
    window_start: str = Field(min_length=1)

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


class QuoteOut(BaseModel):
    water_bill: int = Field(ge=0)
    deposit_due: int = Field(ge=0)
    cap_note: str
    total: int = Field(ge=0)
    quote_hash: str = Field(min_length=1)
    rate_version: str = "v1"
    expires_at: datetime  # UTC, now+15min
    held_jars: int = Field(default=0, ge=0)
    extra_max: int = Field(default=0, ge=0)
