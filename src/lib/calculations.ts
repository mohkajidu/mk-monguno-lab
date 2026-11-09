/**
 * Exact numeric representation & monetary arithmetic utilities.
 * Avoids IEEE-754 floating-point inaccuracies by scaling to integer cents / kobo where necessary.
 */

export function toCents(amount: number): number {
  return Math.round((Number(amount) || 0) * 100);
}

export function fromCents(cents: number): number {
  return Math.round(cents) / 100;
}

export function roundMoney(amount: number): number {
  return fromCents(toCents(amount));
}

export function sumMoney(...amounts: number[]): number {
  const totalCents = amounts.reduce((acc, curr) => acc + toCents(curr), 0);
  return fromCents(totalCents);
}

export function subtractMoney(a: number, b: number): number {
  return fromCents(toCents(a) - toCents(b));
}

export function formatCurrency(amount: number, symbol = '₦'): string {
  const rounded = roundMoney(amount);
  const parts = rounded.toFixed(2).split('.');
  parts[0] = parts[0].replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  return `${symbol} ${parts.join('.')}`;
}

export function calculateVisitBalance(totalAmount: number, paidAmount: number): number {
  const balance = subtractMoney(totalAmount, paidAmount);
  return balance > 0 ? balance : 0;
}

/**
 * Expected Cash Calculation Rule for a Staff Member on a Business Day:
 * = Sum of all non-cancelled payments received by this staff member on this business date where payment_method = 'Cash'.
 * Transfers are explicitly excluded from physical cash reconciliation.
 */
export function calculateExpectedCash(
  payments: Array<{
    amount: number;
    payment_method: string;
    receiving_staff_id: string;
    business_date: string;
    is_cancelled?: boolean;
  }>,
  staffId: string,
  businessDate: string
): number {
  const eligibleCash = payments.filter(
    (p) =>
      p.receiving_staff_id === staffId &&
      p.business_date === businessDate &&
      p.payment_method === 'Cash' &&
      !p.is_cancelled
  );

  return sumMoney(...eligibleCash.map((p) => p.amount));
}

/**
 * Discrepancy Rule:
 * discrepancy = submitted_cash - expected_cash
 * A negative discrepancy represents a cash shortage.
 * A positive discrepancy represents a cash surplus.
 * Exactly 0 means balanced.
 */
export function calculateCashDiscrepancy(physicalSubmitted: number, expectedCash: number): number {
  return subtractMoney(physicalSubmitted, expectedCash);
}

/**
 * Total Received Calculation Rule:
 * Total Received = Cash + Transfer
 */
export function calculateTotalReceived(cash: number, transfer: number): number {
  return sumMoney(cash, transfer);
}

/**
 * Difference Calculation Rule:
 * Difference = Total Received - Total Sales
 * A negative difference represents a shortage (received < sales).
 * A positive difference represents a surplus (received > sales).
 * Exactly 0 means balanced.
 */
export function calculateClosingDifference(totalReceived: number, totalSales: number): number {
  return subtractMoney(totalReceived, totalSales);
}

/**
 * Total Sales: sum of expected cash and expected transfer sales
 */
export function calculateTotalSales(expectedCash: number, expectedTransfer: number): number {
  return sumMoney(expectedCash, expectedTransfer);
}

/**
 * Expected Transfer Calculation Rule for a Staff Member on a Business Day:
 * = Sum of all non-cancelled payments received by this staff member on this business date where payment_method = 'Bank Transfer' (or legacy 'Transfer').
 */
export function calculateExpectedTransfer(
  payments: Array<{
    amount: number;
    payment_method: string;
    receiving_staff_id: string;
    business_date: string;
    is_cancelled?: boolean;
  }>,
  staffId: string,
  businessDate: string
): number {
  const eligibleTransfers = payments.filter(
    (p) =>
      p.receiving_staff_id === staffId &&
      p.business_date === businessDate &&
      (p.payment_method === 'Bank Transfer' || p.payment_method === 'Transfer') &&
      !p.is_cancelled
  );

  return sumMoney(...eligibleTransfers.map((p) => p.amount));
}

/**
 * Get current business date in Africa/Lagos (WAT, UTC+1) according to laboratory cutoff hour (default 0 / midnight).
 */
export function getBusinessDate(cutoffHour = 0, referenceDate = new Date()): string {
  const formatter = new Intl.DateTimeFormat('en-US', {
    timeZone: 'Africa/Lagos',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    hour12: false,
  });

  const parts = formatter.formatToParts(referenceDate);
  let year = parseInt(parts.find((p) => p.type === 'year')?.value || '1970', 10);
  let month = parseInt(parts.find((p) => p.type === 'month')?.value || '1', 10);
  let day = parseInt(parts.find((p) => p.type === 'day')?.value || '1', 10);
  const hour = parseInt(parts.find((p) => p.type === 'hour')?.value || '0', 10);

  // If the Africa/Lagos hour is earlier than the cutoff hour, it belongs to the previous business day
  if (hour < cutoffHour) {
    const d = new Date(Date.UTC(year, month - 1, day - 1));
    year = d.getUTCFullYear();
    month = d.getUTCMonth() + 1;
    day = d.getUTCDate();
  }

  const yyyy = String(year);
  const mm = String(month).padStart(2, '0');
  const dd = String(day).padStart(2, '0');
  return `${yyyy}-${mm}-${dd}`;
}
