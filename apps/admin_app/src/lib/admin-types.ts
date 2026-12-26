/** Wire types mirroring the Workers API responses (money = integer paise). Ported from apps/admin_app/src/lib/types.ts. */

export type Page<T> = { data: T[]; next_cursor?: string; counts?: Record<string, number> };

export type OrderRow = {
  id: string;
  user_id: string;
  n: number;
  e: number;
  water_bill: number;
  deposit_due: number;
  cap_charge: number;
  total: number;
  payment_status: string;
  state: string;
  window_start: string;
  created_at: string;
  cash_collected_paise?: number;
  rider_name?: string | null;
  customer_dues_paise?: number;
};

export type Overview = {
  today: DayPoint;
  series: DayPoint[];
  money: MoneyTotals;
};

export type DayPoint = {
  day: string;
  orders: number;
  gmv_paise: number;
  delivered: number;
  cancelled: number;
  failed: number;
  upi_orders: number;
  cod_orders: number;
  on_time_pct: number | null;
};

export type MoneyTotals = {
  jars_held: number;
  deposit_liability_paise: number;
  dues_paise: number;
  payouts_paid_paise: number;
  payouts_pending_paise: number;
  collected_upi_paise: number;
  collected_cod_paise: number;
};

export type UserRow = {
  id: string;
  phone: string | null;
  name: string | null;
  role: "user" | "vendor" | "admin";
  kyc_status: string;
  suspended: number;
  suspended_reason: string | null;
  suspended_at: string | null;
  created_at: string;
  assigned_vendor_id?: string | null;
  assigned_vendor_name?: string | null;
  custom_container_paise?: number | null;
  vendor_buy_paise?: number | null;
  customer_sell_paise?: number | null;
  margin_paise?: number | null;
  vendor_customer_margin_paise?: number | null;
  is_offline_customer?: boolean | number;
  is_office?: boolean | number;
  daily_jar_limit?: number;
  created_via?: "app" | "vendor" | string;
  created_by_vendor_id?: string | null;
  created_by_vendor_name?: string | null;
  /** 055 tombstone: set after account-deletion purge (earnings snapshot kept). */
  deleted_at?: string | null;
  deleted_earnings_paise?: number | null;
  deleted_orders?: number | null;
  /** Live vendor-profile join — present on /v1/admin/vendors rows only. */
  on_duty?: number | null;
  in_hand?: number | null;
  review_hold?: number | null;
};

export type ZoneRow = {
  id: string;
  name: string;
  pincodes: string;
  active: number;
  vendor_count?: number;
};

export type VendorLeaveRow = {
  id: string;
  vendor_id: string;
  vendor_name?: string | null;
  vendor_phone?: string | null;
  start_date: string;
  end_date: string;
  reason?: string | null;
  status: "pending" | "approved" | "rejected" | string;
  cover_vendor_id?: string | null;
  cover_name?: string | null;
  cover_phone?: string | null;
  reviewed_at?: string | null;
  reviewed_by?: string | null;
  created_at: string;
};

export type UserPricingInfo = {
  sell_paise: number;
  buy_paise: number;
  margin_paise: number;
  is_vendor_created: boolean;
  is_rate_editable: boolean;
  admin_margin_paise: number | null;
  vendor_customer_margin_paise: number | null;
};

export type HouseholdMemberRow = {
  id: string;
  member_user_id?: string | null;
  name?: string;
  phone: string;
  role: "manager" | "receiver" | string;
  status: string;
  created_at?: string | null;
  accepted_at?: string | null;
};

export type UserHouseholdInfo = {
  household_id?: string | null;
  role: "head" | "manager" | "receiver" | "pending_invite" | string;
  entity_user_id: string;
  head_name?: string | null;
  member_count?: number | null;
  members?: HouseholdMemberRow[];
};

export type UserDetail = {
  user: UserRow;
  pricing?: UserPricingInfo;
  household?: UserHouseholdInfo | null;
  orders_count: number;
  spend_paise: number;
  last_order_at: string | null;
  ledger: { held: number; deposit_paid: number; deposit_refunded: number; dues: number };
  active_sessions: number;
  devices: number;
  open_strikes: number;
  recent_orders: Array<{
    id: string;
    total: number;
    state: string;
    payment_status: string;
    created_at: string;
    actor_user_id?: string | null;
    actor_name?: string | null;
  }>;
};

export type VendorCustomerRow = {
  id: string;
  name: string | null;
  phone: string | null;
  suspended: number;
  created_at: string;
  assigned_vendor_id?: string | null;
  created_via?: "app" | "vendor" | string;
  created_by_vendor_id?: string | null;
  is_offline_customer?: boolean | number;
  is_vendor_created?: boolean;
  held: number;
  dues: number;
  custom_container_paise?: number | null;
  effective_sell_paise?: number;
  effective_margin_paise?: number;
};

export type VendorDetail = {
  vendor: UserRow;
  profile: {
    max_stops_per_shift: number;
    max_jars_per_shift: number;
    per_stop_fee: number;
    vendor_buy_paise?: number;
    customer_sell_paise?: number;
    margin_paise?: number;
    vendor_customer_margin_paise?: number;
    active: number;
    on_duty: number;
    in_hand: number;
    kyc_note: string;
    review_hold: number;
  } | null;
  zones: Array<{ id: string; name: string; priority: number }>;
  stops_done: number;
  jars_delivered: number;
  payouts: Array<{
    id: string;
    period: string;
    stops_done: number;
    gross_fee: number;
    deductions: number;
    net: number;
    status: string;
    created_at: string;
  }>;
  strikes: Array<{ id: string; kind: string; severity: number; note: string; created_at: string }>;
  customers?: VendorCustomerRow[];
  customer_summary?: {
    total: number;
    vendor_entered: number;
    vendor_offline: number;
    vendor_claimed: number;
    app_assigned: number;
  };
  daily_series?: Array<{
    date: string;
    stops: number;
    jars: number;
    counter_jars: number;
    cash_paise: number;
    upi_paise: number;
  }>;
};

export type PaymentRow = {
  id: string;
  order_id: string;
  user_id: string;
  amount: number;
  method: "upi" | "cod";
  provider_ref: string | null;
  status: string;
  created_at: string;
  verified_at: string | null;
  order_state: string | null;
  order_payment_status: string | null;
  user_name: string | null;
  user_phone: string | null;
};

export type RefundRow = {
  id: string;
  order_id: string;
  payment_id: string;
  amount: number;
  method: string;
  status: string;
  claimed_by: string | null;
  created_at: string;
  done_at: string | null;
  user_name: string | null;
  user_phone: string | null;
};

export type LedgerRow = {
  customer_id: string;
  held: number;
  deposit_paid: number;
  deposit_refunded: number;
  dues: number;
  customer_name: string | null;
  customer_phone: string | null;
};

export type AuditRow = {
  id: string;
  actor_id: string;
  actor_role: string;
  action: string;
  entity: string;
  entity_id: string;
  before: string;
  after: string;
  trace_id: string;
  created_at: string;
};

export type StrikeRow = {
  id: string;
  subject_id: string;
  kind: string;
  severity: number;
  ref_type: string;
  ref_id: string;
  note: string;
  created_by: string;
  cleared_by: string | null;
  cleared_at: string | null;
  created_at: string;
};

export type QualityRow = {
  id: string;
  order_id: string;
  vendor_id: string;
  batch_code: string;
  reason_code: string;
  description: string;
  vendor_agree: number | null;
  status: "open" | "confirmed" | "rejected";
  resolution: string;
  created_at: string;
};

export type CustodyRow = {
  vendor_id: string;
  name: string | null;
  phone: string | null;
  in_hand: number;
  on_duty: boolean;
  zero: boolean;
};

export type DunningRow = {
  customer_id: string;
  name: string | null;
  phone: string | null;
  dues: number;
};

export type Reconciliation = {
  route_id: string;
  vendor_id: string;
  vendor_name: string;
  stops: number;
  delivered: number;
  failed: number;
  cash: number;
  upi: number;
  jars_out: number;
  empties_expected: number;
};

export type DuesCashCollectionRow = {
  id: string;
  vendor_id: string;
  vendor_name: string;
  customer_id: string;
  customer_name: string;
  actor_id: string;
  actor_role: string;
  collector_name: string;
  amount_paise: number;
  dues_before_paise: number;
  dues_after_paise: number;
  verified_with_code: boolean;
  created_at: string;
};

export type ReconResponse = {
  date: string;
  routes: Reconciliation[];
  jars_out: number;
  deposit_liability: number;
  dues_receivable: number;
  dues_cash_collected_today?: number;
  dues_collections?: DuesCashCollectionRow[];
  platform_margin_today_paise?: number;
  vendor_buy_today_paise?: number;
  margin_owed_today_paise?: number;
  orders_by_state: Array<Record<string, number | string>>;
};

export type ConfigRow = {
  key: string;
  value: string;
  effective_from?: string;
  updated_by?: string;
  updated_at?: string;
};

export type ComplaintRow = {
  id: string;
  order_id: string;
  user_id: string;
  reason_code: string;
  text: string;
  status: string;
  created_at: string;
  resolved_at: string | null;
};

export type VendorOption = { id: string; name: string | null; phone: string | null };

export type CashDeclarationRow = {
  id: string;
  actor_id: string;
  actor_name?: string;
  actor_role: "vendor" | "rider";
  vendor_id: string;
  vendor_name?: string;
  duty_ref: string;
  system_total_paise: number;
  declared_paise: number;
  variance_paise: number;
  note: string;
  status: "submitted" | "confirmed" | "disputed";
  confirmed_by?: string | null;
  confirmer_name?: string;
  confirmed_at?: string | null;
  created_at: string;
};
