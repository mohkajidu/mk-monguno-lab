import React, { useState, useEffect } from 'react';
import {
  DollarSign,
  FlaskConical,
  TrendingUp,
  CreditCard,
  AlertCircle,
  CheckCircle,
  Calendar,
  RefreshCw,
  Clock,
  Check,
  X,
  ExternalLink,
} from 'lucide-react';
import { store } from '../../lib/store';
import { formatCurrency, sumMoney, subtractMoney, getBusinessDate } from '../../lib/calculations';
import type { TestResult, OrderedTest, PatientVisit, Patient } from '../../types';

interface StatCardProps {
  label: string;
  value: string | number;
  icon: React.ElementType;
  color: string;
  sub?: string;
}

const StatCard: React.FC<StatCardProps> = ({
  label,
  value,
  icon: Icon,
  color,
  sub,
}) => (
  <div className="glass-panel" style={{ padding: '1.25rem' }}>
    <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '0.75rem' }}>
      <span style={{ fontSize: '0.75rem', fontWeight: 700, color: 'var(--text-secondary)', textTransform: 'uppercase', letterSpacing: '0.04em' }}>
        {label}
      </span>
      <div
        style={{
          width: '34px',
          height: '34px',
          borderRadius: 'var(--radius-md)',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          background: `${color}20`,
          color,
        }}
      >
        <Icon size={18} />
      </div>
    </div>
    <div style={{ fontSize: '1.6rem', fontWeight: 900, color, lineHeight: 1 }}>{value}</div>
    {sub && <div style={{ fontSize: '0.75rem', color: 'var(--text-muted)', marginTop: '0.35rem' }}>{sub}</div>}
  </div>
);

interface SuperuserDashboardProps {
  onOpenPatientDetails?: (patientId: string) => void;
}

interface PendingReviewItem {
  result: TestResult;
  orderedTest?: OrderedTest;
  visit?: PatientVisit;
  patient?: Patient;
}

export const SuperuserDashboard: React.FC<SuperuserDashboardProps> = ({
  onOpenPatientDetails,
}) => {
  const settings = store.getSettings();
  const [dateFrom, setDateFrom] = useState<string>(() => {
    const d = new Date();
    d.setDate(d.getDate() - 30);
    return d.toISOString().split('T')[0];
  });
  const [dateTo, setDateTo] = useState<string>(getBusinessDate(settings.business_day_cutoff_hour));
  const [isRefreshing, setIsRefreshing] = useState(false);

  // Review Modal state for results submitted for review
  const [reviewModalItem, setReviewModalItem] = useState<PendingReviewItem | null>(null);
  const [isReviewing, setIsReviewing] = useState(false);
  const [reviewError, setReviewError] = useState<string | null>(null);

  // Sync latest central records on mount
  useEffect(() => {
    store.syncAllFromSupabase();
  }, []);

  const handleRefresh = async () => {
    setIsRefreshing(true);
    try {
      await store.syncAllFromSupabase();
    } finally {
      setIsRefreshing(false);
    }
  };

  const patients = store.getPatients();
  const visits = store.getVisits();
  const payments = store.getPayments();
  const transferQueue = store.getTransferVerifications();
  const closings = store.getDailyClosings();
  const staffList = store.getStaffMembers();
  const allResults = store.getTestResults();
  const allOrderedTests = store.getOrderedTests();

  // Visits in date range for Total Sales / Billed & Balances
  const rangeVisits = visits.filter(
    (v) => v.visit_date >= dateFrom && v.visit_date <= dateTo
  );
  const totalSales = sumMoney(...rangeVisits.map((v) => v.total_amount));
  const totalOutstanding = sumMoney(...rangeVisits.map((v) => v.balance_amount));

  // Filter payments by date range
  const rangePayments = payments.filter(
    (p) => p.business_date >= dateFrom && p.business_date <= dateTo && !p.is_cancelled
  );

  const totalCash = sumMoney(...rangePayments.filter((p) => p.payment_method === 'Cash').map((p) => p.amount));
  const totalTransfers = sumMoney(
    ...rangePayments
      .filter((p) => p.payment_method === 'Bank Transfer' || p.payment_method === 'Transfer')
      .map((p) => p.amount)
  );
  const totalReceived = sumMoney(totalCash, totalTransfers);
  const pendingTransfers = transferQueue.filter((t) => t.status === 'pending').length;
  const verifiedTransfers = transferQueue.filter((t) => t.status === 'verified').length;
  const staffConfirmedTransfers = transferQueue.filter((t) => t.status === 'staff_confirmed').length;
  const discrepancyTransfers = transferQueue.filter((t) => t.status === 'discrepancy').length;
  const todayDate = getBusinessDate(settings.business_day_cutoff_hour);
  const activePatientsWithBalance = visits.filter((v) => v.balance_amount > 0).length;

  // Pending results submitted for review or approved awaiting release (Requirement 2 & Blocker Audit)
  const pendingReviewResults: PendingReviewItem[] = allResults
    .filter((r) => r.status === 'submitted_for_review' || r.status === 'approved')
    .map((r) => {
      const ot = allOrderedTests.find((o) => o.id === r.ordered_test_id);
      const v = visits.find((visit) => visit.id === r.visit_id);
      const p = patients.find((pat) => pat.id === r.patient_id) || v?.patient;
      return {
        result: r,
        orderedTest: ot,
        visit: v,
        patient: p,
      };
    });

  // Staff-level breakdown for date range (Option A: Multiple daily cash closings)
  const rangeClosings = closings.filter(
    (c) => c.business_date >= dateFrom && c.business_date <= dateTo
  );

  const staffBreakdown = staffList.map((s) => {
    const staffPayments = rangePayments.filter((p) => p.receiving_staff_id === s.id);
    const cash = sumMoney(...staffPayments.filter((p) => p.payment_method === 'Cash').map((p) => p.amount));
    const transfers = sumMoney(
      ...staffPayments
        .filter((p) => p.payment_method === 'Bank Transfer' || p.payment_method === 'Transfer')
        .map((p) => p.amount)
    );
    const staffRangeClosings = rangeClosings.filter((c) => c.staff_id === s.id);
    const cumulativeCashSubmitted = sumMoney(...staffRangeClosings.map((c) => c.physical_cash_submitted));
    const submissionCount = staffRangeClosings.length;
    const outstandingCash = subtractMoney(cash, cumulativeCashSubmitted);
    const todayClosing = closings.find((c) => c.staff_id === s.id && c.business_date === todayDate);

    return {
      staff: s,
      cash,
      transfers,
      total: sumMoney(cash, transfers),
      todayClosing,
      submissionCount,
      cumulativeCashSubmitted,
      outstandingCash,
      staffRangeClosings,
    };
  }).filter((row) => row.total > 0 || row.submissionCount > 0);

  const totalCumulativeSubmittedAll = sumMoney(
    ...rangeClosings.map((c) => c.physical_cash_submitted)
  );
  const totalOutstandingCashAll = subtractMoney(totalCash, totalCumulativeSubmittedAll);

  const handleReviewAction = async (action: 'approve' | 'release' | 'reject') => {
    if (!reviewModalItem || isReviewing) return;
    setReviewError(null);
    setIsReviewing(true);
    try {
      await store.approveAndReleaseResult(reviewModalItem.result.id, action);
      setReviewModalItem(null);
    } catch (err: unknown) {
      setReviewError(err instanceof Error ? err.message : 'Action failed.');
    } finally {
      setIsReviewing(false);
    }
  };

  return (
    <div style={{ padding: '1.5rem', maxWidth: '1400px', margin: '0 auto' }}>
      {/* Page Header + Date Filter + Refresh */}
      <div
        style={{
          display: 'flex',
          flexWrap: 'wrap',
          alignItems: 'center',
          justifyContent: 'space-between',
          gap: '1rem',
          marginBottom: '1.5rem',
        }}
      >
        <div>
          <h2 style={{ fontSize: '1.5rem', fontWeight: 800 }}>
            Superuser Financial Overview & Reports
          </h2>
          <p style={{ color: 'var(--text-secondary)', fontSize: '0.875rem' }}>
            Consolidated laboratory revenue, staff collections, clinical reviews, transfer verification, and closing reconciliation.
          </p>
        </div>
        <div style={{ display: 'flex', alignItems: 'center', gap: '0.65rem', flexWrap: 'wrap' }}>
          <button
            type="button"
            onClick={handleRefresh}
            disabled={isRefreshing}
            className="btn btn-secondary btn-sm"
            style={{ display: 'flex', alignItems: 'center', gap: '0.4rem', padding: '0.45rem 0.75rem' }}
            title="Fetch latest transactions and clinical results from central Supabase database"
          >
            <RefreshCw size={14} className={isRefreshing ? 'spin' : ''} />
            <span>{isRefreshing ? 'Syncing...' : 'Refresh Central Data'}</span>
          </button>
          <div style={{ display: 'flex', alignItems: 'center', gap: '0.4rem' }}>
            <Calendar size={15} style={{ color: 'var(--cyan-accent)' }} />
            <input
              type="date"
              value={dateFrom}
              onChange={(e) => setDateFrom(e.target.value)}
              className="form-input"
              style={{ width: '145px', padding: '0.4rem 0.65rem' }}
            />
            <span style={{ color: 'var(--text-muted)' }}>—</span>
            <input
              type="date"
              value={dateTo}
              onChange={(e) => setDateTo(e.target.value)}
              className="form-input"
              style={{ width: '145px', padding: '0.4rem 0.65rem' }}
            />
          </div>
        </div>
      </div>

      {/* Top KPI Cards — Authoritative Totals */}
      <div
        style={{
          display: 'grid',
          gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 150px), 1fr))',
          gap: '1rem',
          marginBottom: '2rem',
        }}
      >
        <StatCard
          label="Total Sales (Billed)"
          value={formatCurrency(totalSales, settings.currency_symbol)}
          icon={TrendingUp}
          color="var(--emerald-accent)"
          sub={`${rangeVisits.length} visits in period`}
        />
        <StatCard
          label="Total Amount Received"
          value={formatCurrency(totalReceived, settings.currency_symbol)}
          icon={DollarSign}
          color="var(--cyan-accent)"
          sub={`${rangePayments.length} payment transactions`}
        />
        <StatCard
          label="Total Cash Received"
          value={formatCurrency(totalCash, settings.currency_symbol)}
          icon={DollarSign}
          color="var(--blue-accent)"
          sub="Cash collections across staff"
        />
        <StatCard
          label="Total Bank Transfers"
          value={formatCurrency(totalTransfers, settings.currency_symbol)}
          icon={CreditCard}
          color="var(--purple-accent)"
          sub={
            pendingTransfers > 0
              ? `${pendingTransfers} pending bank check (${staffConfirmedTransfers} staff confirmed)`
              : `${staffConfirmedTransfers} counter confirmed`
          }
        />
        <StatCard
          label="Outstanding Balances"
          value={formatCurrency(totalOutstanding, settings.currency_symbol)}
          icon={AlertCircle}
          color="var(--amber-warning)"
          sub={`${activePatientsWithBalance} visits with balances`}
        />
        <StatCard
          label="Results Awaiting Review"
          value={pendingReviewResults.length}
          icon={FlaskConical}
          color={pendingReviewResults.length > 0 ? 'var(--rose-danger)' : 'var(--text-muted)'}
          sub={pendingReviewResults.length > 0 ? 'Requires superuser approval' : 'All results released'}
        />
        <StatCard
          label="Transfer Discrepancies"
          value={discrepancyTransfers}
          icon={AlertCircle}
          color="var(--rose-danger)"
          sub={`${verifiedTransfers} bank verified, ${staffConfirmedTransfers} counter confirmed`}
        />
      </div>

      {/* REQUIREMENT 2: Clinical Results Awaiting Review & Release */}
      <div className="glass-panel" style={{ overflow: 'hidden', marginBottom: '2rem' }}>
        <div
          style={{
            padding: '1rem 1.25rem',
            borderBottom: '1px solid var(--border-light)',
            display: 'flex',
            justifyContent: 'space-between',
            alignItems: 'center',
            flexWrap: 'wrap',
            gap: '0.5rem',
          }}
        >
          <div>
            <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
              <h3 style={{ fontSize: '1.1rem', fontWeight: 700 }}>
                Clinical Results Awaiting Review & Release
              </h3>
              {pendingReviewResults.length > 0 && (
                <span className="badge badge-danger" style={{ fontSize: '0.75rem', fontWeight: 700 }}>
                  {pendingReviewResults.length} Action Required
                </span>
              )}
            </div>
            <p style={{ fontSize: '0.8rem', color: 'var(--text-secondary)' }}>
              Test results submitted by laboratory scientists awaiting superuser scientific validation and release.
            </p>
          </div>
        </div>

        <div className="table-responsive">
          <table className="data-table">
            <thead>
              <tr>
                <th>Patient</th>
                <th>Test Ordered</th>
                <th>Entered Value</th>
                <th>Performed By</th>
                <th>Submitted At</th>
                <th>Status</th>
                <th>Action</th>
              </tr>
            </thead>
            <tbody>
              {pendingReviewResults.length === 0 ? (
                <tr>
                  <td colSpan={7} style={{ textAlign: 'center', padding: '2rem', color: 'var(--text-muted)' }}>
                    <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: '0.5rem' }}>
                      <CheckCircle size={24} style={{ color: 'var(--emerald-accent)' }} />
                      <span>No laboratory test results are currently awaiting clinical review or release.</span>
                    </div>
                  </td>
                </tr>
              ) : (
                pendingReviewResults.map((item) => (
                  <tr key={item.result.id}>
                    <td>
                      <div
                        style={{
                          fontWeight: 700,
                          cursor: item.patient?.id ? 'pointer' : 'default',
                          color: item.patient?.id ? 'var(--cyan-accent)' : 'inherit',
                          display: 'inline-flex',
                          alignItems: 'center',
                          gap: '0.35rem',
                        }}
                        onClick={() => {
                          if (item.patient?.id && onOpenPatientDetails) {
                            onOpenPatientDetails(item.patient.id);
                          }
                        }}
                        title={item.patient?.id ? 'Click to open patient record' : undefined}
                      >
                        {item.patient?.full_name || 'Patient'}
                        {item.patient?.id && <ExternalLink size={12} />}
                      </div>
                      <div className="code-tag" style={{ fontSize: '0.7rem' }}>
                        {item.patient?.patient_number || '—'}
                      </div>
                    </td>
                    <td>
                      <div style={{ fontWeight: 600 }}>
                        {item.orderedTest?.test_name || 'Laboratory Test'}
                      </div>
                      <span className="code-tag" style={{ fontSize: '0.7rem' }}>
                        {item.orderedTest?.test_code || '—'}
                      </span>
                    </td>
                    <td>
                      <span style={{ fontWeight: 800, fontSize: '0.95rem', color: 'var(--cyan-accent)' }}>
                        {item.result.result_value || '—'}
                      </span>{' '}
                      <span style={{ fontSize: '0.8rem', color: 'var(--text-muted)' }}>
                        {item.result.unit || ''}
                      </span>
                      {item.result.reference_range_used && (
                        <div style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>
                          Ref: {item.result.reference_range_used}
                        </div>
                      )}
                    </td>
                    <td>
                      <div style={{ fontSize: '0.85rem', fontWeight: 600 }}>
                        {item.result.performer_name || 'Laboratory Scientist'}
                      </div>
                    </td>
                    <td style={{ fontSize: '0.8rem', color: 'var(--text-secondary)' }}>
                      {new Date(item.result.created_at).toLocaleDateString()} {new Date(item.result.created_at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}
                    </td>
                    <td>
                      {item.result.status === 'approved' ? (
                        <span
                          className="badge"
                          style={{
                            display: 'inline-flex',
                            alignItems: 'center',
                            gap: '0.3rem',
                            backgroundColor: 'rgba(6, 182, 212, 0.15)',
                            color: 'var(--cyan-accent)',
                            border: '1px solid rgba(6, 182, 212, 0.3)',
                          }}
                        >
                          <CheckCircle size={12} /> Approved (Awaiting Release)
                        </span>
                      ) : (
                        <span className="badge badge-warning" style={{ display: 'inline-flex', alignItems: 'center', gap: '0.3rem' }}>
                          <Clock size={12} /> Submitted for Review
                        </span>
                      )}
                    </td>
                    <td>
                      <button
                        type="button"
                        onClick={() => {
                          setReviewError(null);
                          setReviewModalItem(item);
                        }}
                        className="btn btn-primary btn-sm"
                        style={{ display: 'inline-flex', alignItems: 'center', gap: '0.35rem', whiteSpace: 'nowrap' }}
                      >
                        {item.result.status === 'approved' ? (
                          <>
                            <CheckCircle size={14} /> Release Result
                          </>
                        ) : (
                          <>
                            <Check size={14} /> Review & Action
                          </>
                        )}
                      </button>
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Staff Revenue Breakdown Table & Cumulative Cash Submitted */}
      <div className="glass-panel" style={{ overflow: 'hidden', marginBottom: '2rem' }}>
        <div style={{ padding: '1rem 1.25rem', borderBottom: '1px solid var(--border-light)', display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: '0.75rem' }}>
          <div>
            <h3 style={{ fontSize: '1.1rem', fontWeight: 700 }}>Staff Revenue Breakdown & Daily Cash Closings</h3>
            <p style={{ fontSize: '0.8rem', color: 'var(--text-secondary)' }}>
              Collections, multiple incremental submissions (Option A), and outstanding physical cash balances.
            </p>
          </div>
          <div style={{ display: 'flex', gap: '1rem', flexWrap: 'wrap', fontSize: '0.82rem' }}>
            <span style={{ padding: '0.35rem 0.65rem', background: 'var(--bg-elevated)', borderRadius: 'var(--radius-sm)', border: '1px solid var(--border-light)' }}>
              Combined Submitted: <strong style={{ color: 'var(--cyan-accent)' }}>{formatCurrency(totalCumulativeSubmittedAll, settings.currency_symbol)}</strong>
            </span>
            <span style={{ padding: '0.35rem 0.65rem', background: 'var(--bg-elevated)', borderRadius: 'var(--radius-sm)', border: '1px solid var(--border-light)' }}>
              Combined Outstanding Cash: <strong style={{ color: totalOutstandingCashAll > 0 ? 'var(--amber-accent)' : 'var(--emerald-accent)' }}>{formatCurrency(totalOutstandingCashAll, settings.currency_symbol)}</strong>
            </span>
          </div>
        </div>
        <div className="table-responsive">
          <table className="data-table">
            <thead>
              <tr>
                <th>Staff Member</th>
                <th>Cash Received</th>
                <th>Transfers Recorded</th>
                <th>Total Sales</th>
                <th>Submissions</th>
                <th>Cumulative Cash Submitted</th>
                <th>Outstanding Physical Cash</th>
              </tr>
            </thead>
            <tbody>
              {staffBreakdown.length === 0 ? (
                <tr>
                  <td colSpan={7} style={{ textAlign: 'center', padding: '2rem', color: 'var(--text-muted)' }}>
                    No payment activity or cash submissions in selected date range.
                  </td>
                </tr>
              ) : (
                staffBreakdown.map((row) => (
                  <tr key={row.staff.id}>
                    <td>
                      <div style={{ fontWeight: 700 }}>{row.staff.full_name}</div>
                      <span className={`role-badge ${row.staff.role === 'superuser' ? 'superuser' : 'normal'}`} style={{ fontSize: '0.65rem' }}>
                        {row.staff.role === 'superuser' ? 'Admin' : 'Staff'}
                      </span>
                    </td>
                    <td style={{ fontWeight: 700, color: 'var(--emerald-accent)' }}>
                      {formatCurrency(row.cash, settings.currency_symbol)}
                    </td>
                    <td style={{ fontWeight: 600, color: 'var(--purple-accent)' }}>
                      {formatCurrency(row.transfers, settings.currency_symbol)}
                    </td>
                    <td style={{ fontWeight: 800, fontSize: '1.05rem' }}>
                      {formatCurrency(row.total, settings.currency_symbol)}
                    </td>
                    <td>
                      <span className="badge badge-neutral" style={{ fontWeight: 700 }}>
                        {row.submissionCount} {row.submissionCount === 1 ? 'Submission' : 'Submissions'}
                      </span>
                    </td>
                    <td style={{ fontWeight: 700, color: 'var(--cyan-accent)' }}>
                      {formatCurrency(row.cumulativeCashSubmitted, settings.currency_symbol)}
                    </td>
                    <td>
                      <span
                        className={`badge ${row.outstandingCash === 0
                            ? 'badge-success'
                            : row.outstandingCash > 0
                              ? 'badge-warning'
                              : 'badge-danger'
                          }`}
                        style={{ fontFamily: 'var(--font-mono)' }}
                      >
                        {formatCurrency(row.outstandingCash, settings.currency_symbol)}
                      </span>
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Individual Daily Cash Closing Submissions Table (Option A Audit) */}
      <div className="glass-panel" style={{ overflow: 'hidden', marginBottom: '2rem' }}>
        <div style={{ padding: '1rem 1.25rem', borderBottom: '1px solid var(--border-light)' }}>
          <h3 style={{ fontSize: '1.1rem', fontWeight: 700 }}>Individual Cash-Closing Submissions (Option A — Incremental Records)</h3>
          <p style={{ fontSize: '0.8rem', color: 'var(--text-secondary)' }}>
            Chronological audit of every separate physical cash submission ({rangeClosings.length} records in range). Previous submissions are never overwritten.
          </p>
        </div>
        <div className="table-responsive">
          <table className="data-table">
            <thead>
              <tr>
                <th>Submission ID</th>
                <th>Staff Member</th>
                <th>Business Date</th>
                <th>Submission Time</th>
                <th>Additional Cash Submitted</th>
                <th>Status</th>
              </tr>
            </thead>
            <tbody>
              {rangeClosings.length === 0 ? (
                <tr>
                  <td colSpan={6} style={{ textAlign: 'center', padding: '2rem', color: 'var(--text-muted)' }}>
                    No cash closing submissions recorded for selected period.
                  </td>
                </tr>
              ) : (
                rangeClosings.map((c) => (
                  <tr key={c.id}>
                    <td>
                      <span className="code-tag" style={{ fontFamily: 'var(--font-mono)', fontSize: '0.72rem' }}>
                        {c.id.slice(0, 8)}...
                      </span>
                    </td>
                    <td>
                      <div style={{ fontWeight: 600 }}>{c.staff_name || 'Staff Member'}</div>
                    </td>
                    <td style={{ fontSize: '0.82rem' }}>{c.business_date}</td>
                    <td style={{ fontSize: '0.82rem', color: 'var(--text-secondary)' }}>
                      {new Date(c.submitted_at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}
                    </td>
                    <td style={{ fontWeight: 700, color: 'var(--emerald-accent)', fontFamily: 'var(--font-mono)' }}>
                      +{formatCurrency(c.physical_cash_submitted, settings.currency_symbol)}
                    </td>
                    <td>
                      <span className={`badge ${c.status === 'approved' ? 'badge-success' : 'badge-neutral'}`} style={{ textTransform: 'capitalize' }}>
                        {c.status === 'approved' ? 'Verified' : 'Submitted'}
                      </span>
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* REQUIREMENT 3: Transaction History & Payments Ledger */}
      <div className="glass-panel" style={{ overflow: 'hidden', marginBottom: '2rem' }}>
        <div style={{ padding: '1rem 1.25rem', borderBottom: '1px solid var(--border-light)' }}>
          <h3 style={{ fontSize: '1.1rem', fontWeight: 700 }}>Transaction History & Payments Ledger</h3>
          <p style={{ fontSize: '0.8rem', color: 'var(--text-secondary)' }}>
            All payment transactions recorded across staff devices and authenticated sessions ({rangePayments.length} records in range).
          </p>
        </div>
        <div className="table-responsive">
          <table className="data-table">
            <thead>
              <tr>
                <th>Receipt #</th>
                <th>Date / Business Day</th>
                <th>Patient</th>
                <th>Receiving Staff</th>
                <th>Method</th>
                <th>Amount Received</th>
                <th>Status</th>
              </tr>
            </thead>
            <tbody>
              {rangePayments.length === 0 ? (
                <tr>
                  <td colSpan={7} style={{ textAlign: 'center', padding: '2rem', color: 'var(--text-muted)' }}>
                    No payment transactions recorded for selected period.
                  </td>
                </tr>
              ) : (
                rangePayments.slice(0, 50).map((p) => {
                  const patient = patients.find((pat) => pat.id === p.patient_id);
                  const staff = staffList.find((s) => s.id === p.receiving_staff_id);
                  return (
                    <tr key={p.id}>
                      <td>
                        <span className="code-tag" style={{ fontWeight: 700 }}>
                          {p.receipt_number}
                        </span>
                      </td>
                      <td style={{ fontSize: '0.82rem' }}>
                        <div>{p.business_date}</div>
                        <span style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>
                          {new Date(p.created_at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}
                        </span>
                      </td>
                      <td>
                        <div
                          style={{
                            fontWeight: 600,
                            cursor: p.patient_id ? 'pointer' : 'default',
                            color: p.patient_id ? 'var(--cyan-accent)' : 'inherit',
                            display: 'inline-flex',
                            alignItems: 'center',
                            gap: '0.35rem',
                          }}
                          onClick={() => {
                            if (p.patient_id && onOpenPatientDetails) {
                              onOpenPatientDetails(p.patient_id);
                            }
                          }}
                          title={p.patient_id ? 'Click to open patient record' : undefined}
                        >
                          {patient?.full_name || p.patient?.full_name || 'Historical / Unlinked'}
                          {p.patient_id && <ExternalLink size={12} />}
                        </div>
                        <div className="code-tag" style={{ fontSize: '0.7rem' }}>
                          {patient?.patient_number || p.patient?.patient_number || 'N/A'}
                        </div>
                      </td>
                      <td style={{ fontSize: '0.85rem' }}>
                        {p.receiving_staff_name || staff?.full_name || 'Staff Member'}
                      </td>
                      <td>
                        <span
                          className={`badge ${p.payment_method === 'Cash'
                              ? 'badge-success'
                              : 'badge-purple'
                            }`}
                          style={{
                            background: p.payment_method === 'Cash' ? 'rgba(16, 185, 129, 0.15)' : 'rgba(147, 51, 234, 0.15)',
                            color: p.payment_method === 'Cash' ? 'var(--emerald-accent)' : 'var(--purple-accent)',
                            fontWeight: 700,
                          }}
                        >
                          {p.payment_method}
                        </span>
                      </td>
                      <td style={{ fontWeight: 800, color: 'var(--emerald-accent)', fontSize: '0.95rem' }}>
                        {formatCurrency(p.amount, settings.currency_symbol)}
                      </td>
                      <td>
                        {p.is_cancelled ? (
                          <span className="badge badge-danger">Cancelled</span>
                        ) : p.payment_method === 'Cash' ? (
                          <span className="badge badge-success">Completed</span>
                        ) : p.transfer_verification?.status === 'verified' ? (
                          <span className="badge badge-success">Verified</span>
                        ) : p.transfer_verification?.status === 'staff_confirmed' ? (
                          <span
                            className="badge badge-info"
                            style={{
                              backgroundColor: 'rgba(59, 130, 246, 0.15)',
                              color: '#3b82f6',
                              border: '1px solid rgba(59, 130, 246, 0.3)',
                            }}
                          >
                            Staff Confirmed
                          </span>
                        ) : p.transfer_verification?.status === 'discrepancy' ? (
                          <span className="badge badge-danger">Discrepancy</span>
                        ) : (
                          <span className="badge badge-warning">Pending Verification</span>
                        )}
                      </td>
                    </tr>
                  );
                })
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Outstanding Patient Balances */}
      {activePatientsWithBalance > 0 && (
        <div className="glass-panel" style={{ overflow: 'hidden', marginBottom: '2rem' }}>
          <div style={{ padding: '1rem 1.25rem', borderBottom: '1px solid var(--border-light)' }}>
            <h3 style={{ fontSize: '1.1rem', fontWeight: 700 }}>Outstanding Patient Balances</h3>
            <p style={{ fontSize: '0.8rem', color: 'var(--text-secondary)' }}>
              Patients with uncollected balances. Click any patient to view details and history.
            </p>
          </div>
          <div className="table-responsive">
            <table className="data-table">
              <thead>
                <tr>
                  <th>Patient</th>
                  <th>Visit ID</th>
                  <th>Visit Date</th>
                  <th>Total Billed</th>
                  <th>Amount Paid</th>
                  <th>Balance Due</th>
                </tr>
              </thead>
              <tbody>
                {visits
                  .filter((v) => v.balance_amount > 0)
                  .slice(0, 20)
                  .map((v) => (
                    <tr key={v.id}>
                      <td>
                        <div
                          style={{
                            fontWeight: 600,
                            cursor: v.patient_id ? 'pointer' : 'default',
                            color: v.patient_id ? 'var(--cyan-accent)' : 'inherit',
                            display: 'inline-flex',
                            alignItems: 'center',
                            gap: '0.35rem',
                          }}
                          onClick={() => {
                            if (v.patient_id && onOpenPatientDetails) {
                              onOpenPatientDetails(v.patient_id);
                            }
                          }}
                          title={v.patient_id ? 'Click to open patient record' : undefined}
                        >
                          {v.patient?.full_name}
                          {v.patient_id && <ExternalLink size={12} />}
                        </div>
                        <span className="code-tag" style={{ fontSize: '0.7rem' }}>
                          {v.patient?.patient_number}
                        </span>
                      </td>
                      <td>
                        <span className="code-tag">{v.visit_number}</span>
                      </td>
                      <td style={{ fontSize: '0.82rem' }}>{v.visit_date}</td>
                      <td>{formatCurrency(v.total_amount, settings.currency_symbol)}</td>
                      <td style={{ color: 'var(--emerald-accent)', fontWeight: 600 }}>
                        {formatCurrency(v.paid_amount, settings.currency_symbol)}
                      </td>
                      <td>
                        <span className="badge badge-warning" style={{ fontSize: '0.85rem', fontWeight: 700 }}>
                          {formatCurrency(v.balance_amount, settings.currency_symbol)}
                        </span>
                      </td>
                    </tr>
                  ))}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* REQUIREMENT 2 MODAL: Review & Action for Results Awaiting Approval */}
      {reviewModalItem && (
        <div className="modal-backdrop">
          <div className="modal-content" style={{ maxWidth: '600px', width: '92%' }}>
            <div className="modal-header">
              <div>
                <h3 style={{ fontSize: '1.2rem', fontWeight: 800 }}>Review Clinical Test Result</h3>
                <p style={{ fontSize: '0.8rem', color: 'var(--text-secondary)' }}>
                  Superuser Clinical Approval & Release Workflow
                </p>
              </div>
              <button
                type="button"
                onClick={() => setReviewModalItem(null)}
                className="btn-icon"
                disabled={isReviewing}
              >
                <X size={18} />
              </button>
            </div>

            <div className="modal-body" style={{ display: 'flex', flexDirection: 'column', gap: '1rem' }}>
              {reviewError && (
                <div
                  style={{
                    padding: '0.65rem',
                    background: 'var(--rose-subtle)',
                    color: 'var(--rose-danger)',
                    borderRadius: 'var(--radius-sm)',
                    fontSize: '0.85rem',
                  }}
                >
                  {reviewError}
                </div>
              )}

              {/* Patient & Test Summary Card */}
              <div
                style={{
                  padding: '0.85rem 1rem',
                  borderRadius: 'var(--radius-md)',
                  background: 'var(--bg-input)',
                  border: '1px solid var(--border-light)',
                  display: 'flex',
                  justifyContent: 'space-between',
                  alignItems: 'center',
                  flexWrap: 'wrap',
                  gap: '0.5rem',
                }}
              >
                <div>
                  <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                    <span className="code-tag" style={{ fontWeight: 700 }}>
                      {reviewModalItem.patient?.patient_number || '—'}
                    </span>
                    <span
                      style={{
                        fontWeight: 800,
                        fontSize: '0.95rem',
                        cursor: reviewModalItem.patient?.id ? 'pointer' : 'default',
                        color: reviewModalItem.patient?.id ? 'var(--cyan-accent)' : 'inherit',
                      }}
                      onClick={() => {
                        if (reviewModalItem.patient?.id && onOpenPatientDetails) {
                          setReviewModalItem(null);
                          onOpenPatientDetails(reviewModalItem.patient.id);
                        }
                      }}
                    >
                      {reviewModalItem.patient?.full_name}
                    </span>
                    <span className="role-badge normal" style={{ fontSize: '0.65rem' }}>
                      {reviewModalItem.patient?.age_category || 'Adult'}
                    </span>
                  </div>
                  <div style={{ fontSize: '0.8rem', color: 'var(--text-muted)', marginTop: '0.2rem' }}>
                    Gender: {reviewModalItem.patient?.gender || '—'} • Phone: {reviewModalItem.patient?.phone || 'No phone'}
                  </div>
                </div>
                <div style={{ textAlign: 'right' }}>
                  <div style={{ fontWeight: 700, fontSize: '0.95rem', color: 'var(--emerald-accent)' }}>
                    {reviewModalItem.orderedTest?.test_name}
                  </div>
                  <span className="code-tag">{reviewModalItem.orderedTest?.test_code}</span>
                </div>
              </div>

              {/* Result Finding Box */}
              <div
                style={{
                  padding: '1.25rem',
                  borderRadius: 'var(--radius-md)',
                  background: 'rgba(56, 189, 248, 0.08)',
                  border: '1px solid var(--cyan-accent)',
                  textAlign: 'center',
                }}
              >
                <div style={{ fontSize: '0.75rem', fontWeight: 700, color: 'var(--text-secondary)', textTransform: 'uppercase', marginBottom: '0.25rem' }}>
                  Observed Diagnostic Finding / Value
                </div>
                <div style={{ fontSize: '2rem', fontWeight: 900, color: 'var(--cyan-accent)', letterSpacing: '0.02em' }}>
                  {reviewModalItem.result.result_value || 'No value recorded'}
                  {reviewModalItem.result.unit && (
                    <span style={{ fontSize: '1rem', fontWeight: 600, marginLeft: '0.4rem', color: 'var(--text-secondary)' }}>
                      {reviewModalItem.result.unit}
                    </span>
                  )}
                </div>
                {reviewModalItem.result.reference_range_used && (
                  <div style={{ fontSize: '0.82rem', color: 'var(--text-muted)', marginTop: '0.35rem' }}>
                    Reference Range: <strong style={{ color: 'var(--text-primary)' }}>{reviewModalItem.result.reference_range_used}</strong>
                  </div>
                )}
              </div>

              {/* Performer & Notes */}
              <div style={{ fontSize: '0.85rem', display: 'flex', flexDirection: 'column', gap: '0.4rem' }}>
                <div>
                  <strong>Performed by:</strong> {reviewModalItem.result.performer_name || 'Laboratory Scientist'} on{' '}
                  {new Date(reviewModalItem.result.created_at).toLocaleString()}
                </div>
                <div>
                  <strong>Clinical / Pathologist Notes:</strong>{' '}
                  <span style={{ color: reviewModalItem.result.clinical_notes ? 'var(--text-primary)' : 'var(--text-muted)' }}>
                    {reviewModalItem.result.clinical_notes || 'No clinical notes recorded.'}
                  </span>
                </div>
              </div>
            </div>

            <div className="modal-footer" style={{ justifyContent: 'space-between', flexWrap: 'wrap', gap: '0.5rem' }}>
              <button
                type="button"
                onClick={() => setReviewModalItem(null)}
                className="btn btn-secondary"
                disabled={isReviewing}
              >
                Cancel
              </button>
              <div style={{ display: 'flex', gap: '0.5rem', flexWrap: 'wrap' }}>
                <button
                  type="button"
                  onClick={() => handleReviewAction('reject')}
                  className="btn btn-danger btn-sm"
                  disabled={isReviewing}
                  style={{ display: 'inline-flex', alignItems: 'center', gap: '0.35rem' }}
                >
                  <X size={14} /> Reject
                </button>
                {reviewModalItem.result.status !== 'approved' && (
                  <button
                    type="button"
                    onClick={() => handleReviewAction('approve')}
                    className="btn btn-secondary btn-sm"
                    disabled={isReviewing}
                    style={{ display: 'inline-flex', alignItems: 'center', gap: '0.35rem' }}
                  >
                    <Check size={14} /> Approve Result
                  </button>
                )}
                <button
                  type="button"
                  onClick={() => handleReviewAction('release')}
                  className="btn btn-primary btn-sm"
                  disabled={isReviewing}
                  style={{ display: 'inline-flex', alignItems: 'center', gap: '0.35rem', fontWeight: 800 }}
                >
                  <CheckCircle size={14} />{' '}
                  {reviewModalItem.result.status === 'approved' ? 'Release to Patient' : 'Approve & Release'}
                </button>
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
