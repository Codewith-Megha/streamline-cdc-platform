"""Request/response models."""

from datetime import datetime
from enum import Enum

from pydantic import BaseModel, Field


class OrderStatus(str, Enum):
    created = "created"
    paid = "paid"
    shipped = "shipped"
    cancelled = "cancelled"


class OrderIn(BaseModel):
    customer_id: str = Field(min_length=1, max_length=64)
    # Money is stored as integer cents to avoid floating-point rounding.
    amount_cents: int = Field(ge=0, le=100_000_000)
    currency: str = Field(default="EUR", pattern=r"^[A-Z]{3}$")


class StatusUpdate(BaseModel):
    status: OrderStatus


class Order(OrderIn):
    id: int
    status: OrderStatus
    created_at: datetime
    updated_at: datetime
