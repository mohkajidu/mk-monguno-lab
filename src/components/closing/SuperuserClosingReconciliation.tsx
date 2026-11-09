import React, { useState, useEffect } from 'react';
import {
  Calendar,
  AlertTriangle,
  CheckCircle2,
  DollarSign,
  TrendingDown,
  TrendingUp,
  Clock,
  Edit3,
  X,
  FileText,
  Check,
  Loader2,
  RefreshCw,
} from 'lucide-react';
import { store } from '../../lib/store';
import {
  formatCurrency,
  getBusinessDate,
  calculateExpectedCash,
  calculateExpectedTransfer,
  sumMoney,
  subtractMoney,
} from '../../lib/calculations';
import type { DailyClosing } from '../../types';

export const SuperuserClosingReconciliation: React.FC = () => {
  const settings = store.getSettings();
  const [selectedDate, setSelectedDate] = useState<string>(
    getBusinessDate(settings.business_day_cutoff_hour)
  );
  const [selectedClosingForCorrection, setSelectedClosingForCorrection] = useState<DailyClosing | null>(null);
  const [correctionAmount, setCorrectionAmount] = useState('');
  const [correctionReason, setCorrectionReason] = useState('');
  const [correctionError, setCorrectionError] = useState<string | null>(null);

  // Superuser Reconciliation Modal State
  const [selectedClosingForReconcile, setSelectedClosingForReconcile] = useState<{
    closing: DailyClosing;
    recordedCash: number;
    recordedTransfers: number;
    cumulativeCash: number;
    totalSales: number;
  } | null>(null);
  const [actualTransferInput, setActualTransferInput] = useState('');
  const [reconciliationNotes, setReconciliationNotes] = useState('');
  const [reconciliationError, setReconciliationError] = useState<string | null>(null);
  const [isReconciling, setIsReconciling] = useState(false);
  const [isSyncing, setIsSyncing] = useState(false);

  const [verificationFeedback, setVerificationFeedback] = useState<{ type: 'success' | 'error'; message: string } | null>(null);

  // Sync closings and payments on mount and date change
  const handleSync = async () => {
    setIsSyncing(true);
    try {
      await Promise.allSettled([
        store.syncClosingsFromSupabase(),
        store.syncPaymentsFromSupabase(),
      ]);
    } catch (err: unknown) {
      setVerificationFeedback({
        type: 'error',
        message: err instanceof Error ? err.message : 'Failed to sync closing data from database.',
      });
    } finally {
      setIsSyncing(false);
    }
  };

  useEffect(() => {
    handleSync();
  }, [selectedDate]);

  const staffList = store.getStaffMembers().filter((s) => s.is_active);
  const payments = store.getPayments();
  const closings = store.getDailyClosings().filter((c) => c.business_date === selectedDate);

  // Map each staff member's collections, submissions, and calculated difference
  const reconciliationData = staffList.map((staff) => {
    const staffPayments = payments.filter(
      (p) => p.receiving_staff_id === staff.id && p.business_date === selectedDate && !p.is_cancelled
    );
    const recordedCash = calculateExpectedCash(payments, staff.id, selectedDate);
    const recordedTransfers = calculateExpectedTransfer(payments, staff.id, selectedDate);
    const totalSales = sumMoney(recordedCash, recordedTransfers);

    const staffClosings = closings
      .filter((c) => c.staff_id === staff.id)
      .sort((a, b) => {
        const timeDiff = new Date(b.submitted_at).getTime() - new Date(a.submitted_at).getTime();
        if (timeDiff !== 0) return timeDiff;
        return b.id.localeCompare(a.id);
      });
    const closing = staffClosings[0]; // Latest closing for status / verification
    const submissionCount = staffClosings.length;

    // Identify whether closing is a pre-migration historical record (single cash only)
    const isHistorical = !!(closing && closing.reconciliation_version == null && closing.total_sales == null);

    // Option A Cumulative Cash: sum of all incremental physical cash submissions for today
    const actualCash = sumMoney(...staffClosings.map((c) => c.physical_cash_submitted));
    const actualTransfer = closing
      ? (isHistorical ? null : (closing.transfer_amount_submitted ?? 0))
      : 0;
    const totalReceived = closing
      ? (isHistorical ? null : sumMoney(actualCash, actualTransfer ?? 0))
      : 0;
    const difference = closing
      ? (isHistorical ? null : subtractMoney(totalReceived ?? 0, totalSales))
      : 0;

    return {
      staff,
      hasActivity: staffPayments.length > 0,
      recordedCash,
      recordedTransfers,
      totalSales,
      closing,
      staffClosings,
      submissionCount,
      isHistorical,
      actualCash,
      actualTransfer,
      totalReceived,
      difference,
      status: closing
        ? closing.status
        : staffPayments.length > 0
        ? ('missing' as const)
        : ('idle' as const),
    };
  });

  // Aggregate totals across all staff
  const totalSalesAll = sumMoney(...reconciliationData.map((d) => d.totalSales));
  const totalCashSubmittedAll = sumMoney(
    ...reconciliationData.filter((d) => d.closing).map((d) => d.actualCash)
  );
  const totalTransferSubmittedAll = sumMoney(
    ...reconciliationData
      .filter((d) => d.closing && !d.isHistorical && d.actualTransfer !== null)
      .map((d) => d.actualTransfer as number)
  );
  const totalReceivedAll = sumMoney(
    ...reconciliationData
      .filter((d) => d.closing && !d.isHistorical && d.totalReceived !== null)
      .map((d) => d.totalReceived as number)
  );
  const totalDifferenceAll = sumMoney(
    ...reconciliationData
      .filter((d) => d.closing && !d.isHistorical && d.difference !== null)
      .map((d) => d.difference as number)
  );

  const handleOpenCorrection = (closing: DailyClosing) => {
    setSelectedClosingForCorrection(closing);
    setCorrectionAmount(String(closing.physical_cash_submitted));
    setCorrectionReason('');
    setCorrectionError(null);
  };

  const handleSaveCorrection = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!selectedClosingForCorrection) return;
    const newAmount = parseFloat(correctionAmount);
    if (isNaN(newAmount) || newAmount < 0) {
      setCorrectionError('Please enter a valid non-negative physical cash amount.');
      return;
    }
    if (!correctionReason.trim()) {
      setCorrectionError('Please provide a mandatory authorized reason for this closing correction.');
      return;
    }

    try {
      await store.authorizeClosingCorrection(
        selectedClosingForCorrection.id,
        newAmount,
        correctionReason.trim()
      );
      setSelectedClosingForCorrection(null);
      setVerificationFeedback({
        type: 'success',
        message: 'Closing correction authorized and recorded with audit trail.',
      });
    } catch (err: unknown) {
      setCorrectionError(err instanceof Error ? err.message : 'Correction failed.');
    }
  };

  const handleOpenReconcile = (row: typeof reconciliationData[0]) => {
    if (!row.closing) return;
    setSelectedClosingForReconcile({
      closing: row.closing,
      recordedCash: row.recordedCash,
      recordedTransfers: row.recordedTransfers,
      cumulativeCash: row.actualCash,
      totalSales: row.totalSales,
    });
    const initialTransfer =
      row.closing.transfer_amount_submitted && row.closing.transfer_amount_submitted > 0
        ? String(row.closing.transfer_amount_submitted)
        : String(row.recordedTransfers);
    setActualTransferInput(initialTransfer);
    setReconciliationNotes(row.closing.review_notes || '');
    setReconciliationError(null);
  };

  const handleCommitReconciliation = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!selectedClosingForReconcile) return;
    const transferAmt = parseFloat(actualTransferInput);
    if (isNaN(transferAmt) || transferAmt < 0) {
      setReconciliationError('Please enter a valid, non-negative bank transfer amount.');
      return;
    }

    try {
      setIsReconciling(true);
      setReconciliationError(null);
      await store.reconcileDailyClosing(
        selectedClosingForReconcile.closing.id,
        transferAmt,
        reconciliationNotes.trim() || undefined
      );
      setSelectedClosingForReconcile(null);
      setVerificationFeedback({
        type: 'success',
        message: `Daily closing for ${selectedClosingForReconcile.closing.staff_name} reconciled and approved.`,
      });
    } catch (err: unknown) {
      setReconciliationError(err instanceof Error ? err.message : 'Reconciliation failed.');
    } finally {
      setIsReconciling(false);
    }
  };

  return (
    <div style={{ padding: '1.5rem', maxWidth: '1400px', margin: '0 auto' }}>
      {/* Header & Date Filter */}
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
          <h2 style={{ fontSize: '1.5rem', fontWeight: 800, color: 'var(--text-primary)' }}>
            Daily Closing & Financial Reconciliation
          </h2>
          <p style={{ color: 'var(--text-secondary)', fontSize: '0.875rem' }}>
            Authoritative superuser verification: separate cash & transfer reconciliation, total received vs. sales, and closing verification.
          </p>
        </div>

        <div style={{ display: 'flex', alignItems: 'center', gap: '0.75rem', flexWrap: 'wrap' }}>
          <button
            type="button"
            onClick={handleSync}
            disabled={isSyncing}
            className="btn btn-secondary btn-sm"
            style={{ display: 'flex', alignItems: 'center', gap: '0.4rem', padding: '0.45rem 0.75rem' }}
            title="Refresh daily closings and payments from central database"
          >
            <RefreshCw size={14} className={isSyncing ? 'spin' : ''} />
            <span>{isSyncing ? 'Syncing...' : 'Refresh Records'}</span>
          </button>

          <div style={{ display: 'flex', alignItems: 'center', gap: '0.4rem' }}>
            <Calendar size={16} style={{ color: 'var(--cyan-accent)' }} />
            <span style={{ fontSize: '0.85rem', fontWeight: 600, color: 'var(--text-secondary)' }}>
              Business Date:
            </span>
          </div>
          <input
            type="date"
            value={selectedDate}
            onChange={(e) => {
              setSelectedDate(e.target.value);
              setVerificationFeedback(null);
            }}
            className="form-input"
            style={{ width: '160px', padding: '0.45rem 0.65rem' }}
          />
        </div>
      </div>

      {verificationFeedback && (
        <div
          style={{
            padding: '0.75rem 1rem',
            borderRadius: 'var(--radius-md)',
            marginBottom: '1.25rem',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            background:
              verificationFeedback.type === 'success'
                ? 'var(--emerald-subtle)'
                : 'var(--rose-subtle)',
            border: `1px solid ${
              verificationFeedback.type === 'success'
                ? 'var(--emerald-border)'
                : 'rgba(244, 63, 94, 0.3)'
            }`,
            color:
              verificationFeedback.type === 'success'
                ? 'var(--emerald-accent)'
                : 'var(--rose-danger)',
            fontSize: '0.875rem',
          }}
        >
          <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
            {verificationFeedback.type === 'success' ? (
              <CheckCircle2 size={18} />
            ) : (
              <AlertTriangle size={18} />
            )}
            <span>{verificationFeedback.message}</span>
          </div>
          <button
            onClick={() => setVerificationFeedback(null)}
            style={{ background: 'transparent', border: 'none', color: 'inherit', cursor: 'pointer' }}
          >
            ✕
          </button>
        </div>
      )}

      {/* Aggregate Financial Overview Cards (Displaying the 5 key figures) */}
      <div
        style={{
          display: 'grid',
          gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 210px), 1fr))',
          gap: '1rem',
          marginBottom: '1.5rem',
        }}
      >
        {/* Figure 1: Total Sales */}
        <div className="glass-panel" style={{ padding: '1.25rem' }}>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '0.5rem' }}>
            <span style={{ fontSize: '0.75rem', color: 'var(--text-secondary)', fontWeight: 700, textTransform: 'uppercase' }}>
              1. Total Sales
            </span>
            <DollarSign size={18} style={{ color: 'var(--cyan-accent)' }} />
          </div>
          <div style={{ fontSize: '1.45rem', fontWeight: 800, color: 'var(--cyan-accent)', fontFamily: 'var(--font-mono)' }}>
            {formatCurrency(totalSalesAll, settings.currency_symbol)}
          </div>
          <span style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>
            System recorded sales (Cash + Transfer)
          </span>
        </div>

        {/* Figure 2: Actual Cash */}
        <div className="glass-panel" style={{ padding: '1.25rem' }}>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '0.5rem' }}>
            <span style={{ fontSize: '0.75rem', color: 'var(--text-secondary)', fontWeight: 700, textTransform: 'uppercase' }}>
              2. Actual Cash
            </span>
            <CheckCircle2 size={18} style={{ color: 'var(--emerald-accent)' }} />
          </div>
          <div style={{ fontSize: '1.45rem', fontWeight: 800, color: 'var(--emerald-accent)', fontFamily: 'var(--font-mono)' }}>
            {formatCurrency(totalCashSubmittedAll, settings.currency_symbol)}
          </div>
          <span style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>
            Total cash counted & submitted
          </span>
        </div>

        {/* Figure 3: Actual Transfer */}
        <div className="glass-panel" style={{ padding: '1.25rem' }}>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '0.5rem' }}>
            <span style={{ fontSize: '0.75rem', color: 'var(--text-secondary)', fontWeight: 700, textTransform: 'uppercase' }}>
              3. Actual Transfer
            </span>
            <FileText size={18} style={{ color: 'var(--purple-accent)' }} />
          </div>
          <div style={{ fontSize: '1.45rem', fontWeight: 800, color: 'var(--purple-accent)', fontFamily: 'var(--font-mono)' }}>
            {formatCurrency(totalTransferSubmittedAll, settings.currency_symbol)}
          </div>
          <span style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>
            Total transfers reported & submitted
          </span>
        </div>

        {/* Figure 4: Total Received */}
        <div className="glass-panel" style={{ padding: '1.25rem' }}>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '0.5rem' }}>
            <span style={{ fontSize: '0.75rem', color: 'var(--text-secondary)', fontWeight: 700, textTransform: 'uppercase' }}>
              4. Total Received
            </span>
            <CheckCircle2 size={18} style={{ color: 'var(--cyan-accent)' }} />
          </div>
          <div style={{ fontSize: '1.45rem', fontWeight: 800, color: 'var(--text-primary)', fontFamily: 'var(--font-mono)' }}>
            {formatCurrency(totalReceivedAll, settings.currency_symbol)}
          </div>
          <span style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>
            Actual Cash + Actual Transfer
          </span>
        </div>

        {/* Figure 5: Difference */}
        <div className="glass-panel" style={{ padding: '1.25rem' }}>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '0.5rem' }}>
            <span style={{ fontSize: '0.75rem', color: 'var(--text-secondary)', fontWeight: 700, textTransform: 'uppercase' }}>
              5. Net Difference
            </span>
            {totalDifferenceAll < 0 ? (
              <TrendingDown size={18} style={{ color: 'var(--rose-danger)' }} />
            ) : totalDifferenceAll > 0 ? (
              <TrendingUp size={18} style={{ color: 'var(--amber-warning)' }} />
            ) : (
              <CheckCircle2 size={18} style={{ color: 'var(--emerald-accent)' }} />
            )}
          </div>
          <div
            style={{
              fontSize: '1.45rem',
              fontWeight: 800,
              fontFamily: 'var(--font-mono)',
              color:
                totalDifferenceAll < 0
                  ? 'var(--rose-danger)'
                  : totalDifferenceAll > 0
                  ? 'var(--amber-warning)'
                  : 'var(--emerald-accent)',
            }}
          >
            {formatCurrency(totalDifferenceAll, settings.currency_symbol)}
          </div>
          <span style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>
            {totalDifferenceAll < 0
              ? 'Shortage (Received < Sales)'
              : totalDifferenceAll > 0
              ? 'Surplus (Received > Sales)'
              : 'Exact Match / Balanced'}
          </span>
        </div>
      </div>

      {/* Staff Breakdown Table with All 5 Figures & Superuser Verification */}
      <div className="glass-panel" style={{ overflow: 'hidden' }}>
        <div
          style={{
            padding: '1rem 1.25rem',
            borderBottom: '1px solid var(--border-light)',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
          }}
        >
          <div>
            <h3 style={{ fontSize: '1.05rem', fontWeight: 700 }}>Staff Daily Closing Reconciliation</h3>
            <span style={{ fontSize: '0.78rem', color: 'var(--text-muted)' }}>
              Displaying all five figures: Total Sales, Cash, Transfer, Total Received, and Difference
            </span>
          </div>
          <span style={{ fontSize: '0.8rem', color: 'var(--text-secondary)' }}>
            {closings.length} submitted / {staffList.length} total active staff
          </span>
        </div>

        <div className="table-responsive">
          <table className="data-table">
            <thead>
              <tr>
                <th>Staff Member</th>
                <th>Total Sales</th>
                <th>Actual Cash</th>
                <th>Actual Transfer</th>
                <th>Total Received</th>
                <th>Difference</th>
                <th>Submission Time</th>
                <th>Status & Verification</th>
                <th>Actions</th>
              </tr>
            </thead>
            <tbody>
              {reconciliationData.map((row) => {
                const closing = row.closing;
                const isShortage = closing && row.difference !== null && row.difference < 0;
                const isSurplus = closing && row.difference !== null && row.difference > 0;
                const isVerified = closing && closing.status === 'approved';

                return (
                  <tr key={row.staff.id}>
                    <td>
                      <div style={{ fontWeight: 600 }}>{row.staff.full_name}</div>
                      <div style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>
                        {row.staff.email} ·{' '}
                        <span className={`role-badge ${row.staff.role === 'superuser' ? 'superuser' : 'normal'}`} style={{ display: 'inline', padding: '0.1rem 0.35rem', fontSize: '0.68rem' }}>
                          {row.staff.role === 'superuser' ? 'Superuser' : 'Staff'}
                        </span>
                      </div>
                    </td>

                    {/* Figure 1: Total Sales */}
                    <td>
                      <div style={{ fontWeight: 700, color: 'var(--cyan-accent)' }}>
                        {formatCurrency(row.totalSales, settings.currency_symbol)}
                      </div>
                      <div style={{ fontSize: '0.7rem', color: 'var(--text-muted)' }}>
                        Cash: {formatCurrency(row.recordedCash, settings.currency_symbol)} · Trf: {formatCurrency(row.recordedTransfers, settings.currency_symbol)}
                      </div>
                    </td>

                    {/* Figure 2: Actual Cash */}
                    <td style={{ fontWeight: 600, color: 'var(--emerald-accent)' }}>
                      {closing ? (
                        formatCurrency(row.actualCash, settings.currency_symbol)
                      ) : (
                        <span style={{ color: 'var(--text-muted)' }}>—</span>
                      )}
                    </td>

                    {/* Figure 3: Actual Transfer */}
                    <td style={{ fontWeight: 600, color: 'var(--purple-accent)' }}>
                      {closing ? (
                        row.isHistorical ? (
                          <span className="badge badge-neutral" style={{ fontSize: '0.7rem' }}>Unavailable (Legacy)</span>
                        ) : (
                          formatCurrency(row.actualTransfer ?? 0, settings.currency_symbol)
                        )
                      ) : (
                        <span style={{ color: 'var(--text-muted)' }}>—</span>
                      )}
                    </td>

                    {/* Figure 4: Total Received (Cash + Transfer) */}
                    <td style={{ fontWeight: 800, color: 'var(--text-primary)' }}>
                      {closing ? (
                        row.isHistorical ? (
                          <span className="badge badge-neutral" style={{ fontSize: '0.7rem' }}>Unavailable (Legacy)</span>
                        ) : (
                          formatCurrency(row.totalReceived ?? 0, settings.currency_symbol)
                        )
                      ) : (
                        <span style={{ color: 'var(--text-muted)' }}>—</span>
                      )}
                    </td>

                    {/* Figure 5: Difference (Total Received - Total Sales) */}
                    <td>
                      {closing ? (
                        row.isHistorical ? (
                          <span className="badge badge-neutral" style={{ fontSize: '0.7rem' }} title={`Legacy cash discrepancy: ${formatCurrency(closing.cash_discrepancy, settings.currency_symbol)}`}>
                            Legacy Cash ({formatCurrency(closing.cash_discrepancy, settings.currency_symbol)})
                          </span>
                        ) : (
                          <span
                            className={`badge ${
                              isShortage
                                ? 'badge-danger'
                                : isSurplus
                                ? 'badge-warning'
                                : 'badge-success'
                            }`}
                          >
                            {isShortage && <TrendingDown size={12} />}
                            {isSurplus && <TrendingUp size={12} />}
                            {!isShortage && !isSurplus && <CheckCircle2 size={12} />}
                            {formatCurrency(row.difference ?? 0, settings.currency_symbol)}
                          </span>
                        )
                      ) : (
                        <span style={{ color: 'var(--text-muted)' }}>—</span>
                      )}
                    </td>

                    {/* Submission Time */}
                    <td>
                      {closing ? (
                        <div style={{ display: 'flex', alignItems: 'center', gap: '0.35rem', fontSize: '0.78rem' }}>
                          <Clock size={13} style={{ color: 'var(--text-muted)' }} />
                          <span>
                            {new Date(closing.submitted_at).toLocaleTimeString([], {
                              hour: '2-digit',
                              minute: '2-digit',
                            })}
                          </span>
                        </div>
                      ) : (
                        <span style={{ color: 'var(--text-muted)' }}>—</span>
                      )}
                    </td>

                    {/* Status & Verification */}
                    <td>
                      {closing ? (
                        <div>
                          <span
                            className={`badge ${
                              isVerified
                                ? 'badge-success'
                                : closing.status === 'corrected'
                                ? 'badge-info'
                                : (row.isHistorical ? closing.cash_discrepancy !== 0 : row.difference !== 0)
                                ? 'badge-warning'
                                : 'badge-neutral'
                            }`}
                          >
                            {isVerified
                              ? 'Verified'
                              : closing.status === 'corrected'
                              ? 'Corrected'
                              : (row.isHistorical ? closing.cash_discrepancy !== 0 : row.difference !== 0)
                              ? 'Discrepancy'
                              : 'Submitted'}
                          </span>
                          {closing.reviewed_by && (
                            <div style={{ fontSize: '0.68rem', color: 'var(--text-muted)', marginTop: '0.2rem' }}>
                              by {closing.reviewer_name || 'Superuser'}
                            </div>
                          )}
                        </div>
                      ) : row.hasActivity ? (
                        <span className="badge badge-danger">
                          <AlertTriangle size={12} />
                          Not Submitted
                        </span>
                      ) : (
                        <span className="badge badge-neutral">No Activity</span>
                      )}
                    </td>

                    {/* Actions: Reconcile & Correct */}
                    <td>
                      {closing && (
                        <div style={{ display: 'flex', alignItems: 'center', gap: '0.4rem' }}>
                          <button
                            onClick={() => handleOpenReconcile(row)}
                            className={`btn btn-sm ${isVerified ? 'btn-secondary' : 'btn-primary'}`}
                            title={isVerified ? 'View closing reconciliation details' : 'Open closing to confirm transfers and submit reconciliation'}
                            style={{ padding: '0.3rem 0.65rem', fontSize: '0.75rem', gap: '0.25rem' }}
                          >
                            {isVerified ? (
                              <CheckCircle2 size={12} style={{ color: 'var(--emerald-accent)' }} />
                            ) : (
                              <Check size={12} />
                            )}
                            <span>{isVerified ? 'Reconciled' : 'Reconcile'}</span>
                          </button>

                          <button
                            onClick={() => handleOpenCorrection(closing)}
                            className="btn btn-secondary btn-sm"
                            title="Authorize cash correction"
                            style={{ padding: '0.3rem 0.5rem', fontSize: '0.75rem' }}
                          >
                            <Edit3 size={12} />
                          </button>
                        </div>
                      )}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      </div>

      {/* Authorized Correction Modal */}
      {selectedClosingForCorrection && (
        <div className="modal-overlay" onClick={() => setSelectedClosingForCorrection(null)}>
          <div
            className="modal-content"
            style={{ maxWidth: '480px' }}
            onClick={(e) => e.stopPropagation()}
          >
            <div className="modal-header">
              <h3 style={{ fontSize: '1.05rem', fontWeight: 700 }}>
                Authorize Closing Cash Correction
              </h3>
              <button
                onClick={() => setSelectedClosingForCorrection(null)}
                className="btn btn-secondary btn-sm"
              >
                <X size={15} />
              </button>
            </div>
            <form onSubmit={handleSaveCorrection}>
              <div className="modal-body">
                <p style={{ fontSize: '0.85rem', color: 'var(--text-secondary)', marginBottom: '1.1rem' }}>
                  Superuser override for <strong>{selectedClosingForCorrection.staff_name}</strong> on{' '}
                  <strong>{selectedClosingForCorrection.business_date}</strong>. This correction will be permanently logged in the audit trail.
                </p>

                {correctionError && (
                  <div
                    style={{
                      padding: '0.65rem',
                      background: 'var(--rose-subtle)',
                      border: '1px solid rgba(244, 63, 94, 0.3)',
                      color: 'var(--rose-danger)',
                      borderRadius: 'var(--radius-sm)',
                      fontSize: '0.85rem',
                      marginBottom: '1rem',
                    }}
                  >
                    {correctionError}
                  </div>
                )}

                <div className="form-group">
                  <label className="form-label">Previous Cash Submitted</label>
                  <input
                    type="text"
                    disabled
                    value={formatCurrency(
                      selectedClosingForCorrection.physical_cash_submitted,
                      settings.currency_symbol
                    )}
                    className="form-input"
                    style={{ background: 'var(--bg-elevated)', opacity: 0.8 }}
                  />
                </div>

                <div className="form-group">
                  <label className="form-label">Correct Physical Cash Amount ({settings.currency_symbol})</label>
                  <input
                    type="number"
                    step="0.01"
                    min="0"
                    required
                    value={correctionAmount}
                    onChange={(e) => setCorrectionAmount(e.target.value)}
                    className="form-input"
                    placeholder="0.00"
                    autoFocus
                  />
                </div>

                <div className="form-group">
                  <label className="form-label">Mandatory Correction Reason</label>
                  <textarea
                    required
                    rows={3}
                    value={correctionReason}
                    onChange={(e) => setCorrectionReason(e.target.value)}
                    className="form-textarea"
                    placeholder="e.g. Recounted by Chief Accountant; cashier omitted envelope..."
                  />
                </div>
              </div>
              <div className="modal-footer">
                <button
                  type="button"
                  onClick={() => setSelectedClosingForCorrection(null)}
                  className="btn btn-secondary"
                >
                  Cancel
                </button>
                <button type="submit" className="btn btn-primary">
                  Authorize & Save
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Superuser Daily Closing Reconciliation Modal */}
      {selectedClosingForReconcile && (
        <div className="modal-overlay" onClick={() => setSelectedClosingForReconcile(null)}>
          <div
            className="modal-content"
            style={{ maxWidth: '520px' }}
            onClick={(e) => e.stopPropagation()}
          >
            <div className="modal-header">
              <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                <CheckCircle2 size={18} style={{ color: 'var(--emerald-accent)' }} />
                <h3 style={{ fontSize: '1.05rem', fontWeight: 700 }}>
                  Reconcile Daily Closing — {selectedClosingForReconcile.closing.staff_name}
                </h3>
              </div>
              <button
                onClick={() => setSelectedClosingForReconcile(null)}
                className="btn btn-secondary btn-sm"
              >
                <X size={15} />
              </button>
            </div>

            <form onSubmit={handleCommitReconciliation}>
              <div className="modal-body">
                <p style={{ fontSize: '0.85rem', color: 'var(--text-secondary)', marginBottom: '1rem' }}>
                  Reconciliation for <strong>{selectedClosingForReconcile.closing.staff_name}</strong> on business date <strong>{selectedClosingForReconcile.closing.business_date}</strong>. Review staff physical cash, confirm bank transfer deposits, and finalize the closing.
                </p>

                {reconciliationError && (
                  <div
                    style={{
                      padding: '0.65rem',
                      background: 'var(--rose-subtle)',
                      border: '1px solid rgba(244, 63, 94, 0.3)',
                      color: 'var(--rose-danger)',
                      borderRadius: 'var(--radius-sm)',
                      fontSize: '0.85rem',
                      marginBottom: '1rem',
                    }}
                  >
                    {reconciliationError}
                  </div>
                )}

                {/* 1. Staff Physical Cash (Read-Only) */}
                <div className="form-group" style={{ marginBottom: '1rem' }}>
                  <label className="form-label" style={{ display: 'flex', justifyContent: 'space-between' }}>
                    <span>1. Staff Physical Cash Count (Read-Only)</span>
                    <span style={{ fontSize: '0.75rem', color: 'var(--text-muted)' }}>Preserved</span>
                  </label>
                  <input
                    type="text"
                    disabled
                    value={formatCurrency(selectedClosingForReconcile.cumulativeCash, settings.currency_symbol)}
                    className="form-input"
                    style={{ background: 'var(--bg-elevated)', opacity: 0.9, fontWeight: 700, color: 'var(--emerald-accent)' }}
                  />
                  <span style={{ fontSize: '0.72rem', color: 'var(--text-muted)', display: 'block', marginTop: '0.2rem' }}>
                    Cashier's original physical cash handover is strictly preserved without modification.
                  </span>
                </div>

                {/* 2. Expected vs Admin-Confirmed Bank Transfers */}
                <div className="form-group" style={{ marginBottom: '1rem' }}>
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '0.35rem' }}>
                    <label className="form-label" style={{ margin: 0 }}>
                      2. Confirmed Bank Transfer Amount ({settings.currency_symbol}) *
                    </label>
                    <span style={{ fontSize: '0.75rem', color: 'var(--purple-accent)', fontWeight: 600 }}>
                      System Recorded: {formatCurrency(selectedClosingForReconcile.recordedTransfers, settings.currency_symbol)}
                    </span>
                  </div>
                  <input
                    type="number"
                    step="0.01"
                    min="0"
                    required
                    disabled={selectedClosingForReconcile.closing.status === 'approved'}
                    value={actualTransferInput}
                    onChange={(e) => setActualTransferInput(e.target.value)}
                    className="form-input"
                    placeholder="0.00"
                    style={{ fontWeight: 700, fontSize: '1rem' }}
                  />
                  <span style={{ fontSize: '0.72rem', color: 'var(--text-muted)', display: 'block', marginTop: '0.2rem' }}>
                    Enter the total bank transfer credits confirmed on the laboratory bank statement for this staff's shift.
                  </span>
                </div>

                {/* 3. Live Calculations Summary */}
                {(() => {
                  const enteredTransfer = parseFloat(actualTransferInput) || 0;
                  const liveTotalReceived = sumMoney(selectedClosingForReconcile.cumulativeCash, enteredTransfer);
                  const liveDifference = subtractMoney(liveTotalReceived, selectedClosingForReconcile.totalSales);
                  const isShortage = liveDifference < 0;
                  const isSurplus = liveDifference > 0;

                  return (
                    <div
                      style={{
                        padding: '0.85rem',
                        background: 'var(--bg-input)',
                        borderRadius: 'var(--radius-md)',
                        marginBottom: '1rem',
                        border: '1px solid var(--border-light)',
                      }}
                    >
                      <div style={{ fontSize: '0.75rem', fontWeight: 700, color: 'var(--text-secondary)', textTransform: 'uppercase', marginBottom: '0.5rem' }}>
                        Reconciliation Preview
                      </div>
                      <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr 1fr', gap: '0.5rem', textAlign: 'center' }}>
                        <div>
                          <div style={{ fontSize: '0.7rem', color: 'var(--text-muted)' }}>Total Sales</div>
                          <div style={{ fontWeight: 700, color: 'var(--cyan-accent)', fontSize: '0.9rem' }}>
                            {formatCurrency(selectedClosingForReconcile.totalSales, settings.currency_symbol)}
                          </div>
                        </div>
                        <div>
                          <div style={{ fontSize: '0.7rem', color: 'var(--text-muted)' }}>Total Received</div>
                          <div style={{ fontWeight: 800, color: 'var(--text-primary)', fontSize: '0.9rem' }}>
                            {formatCurrency(liveTotalReceived, settings.currency_symbol)}
                          </div>
                        </div>
                        <div>
                          <div style={{ fontSize: '0.7rem', color: 'var(--text-muted)' }}>Difference</div>
                          <div
                            style={{
                              fontWeight: 800,
                              fontSize: '0.9rem',
                              color: isShortage ? 'var(--rose-danger)' : isSurplus ? 'var(--amber-warning)' : 'var(--emerald-accent)',
                            }}
                          >
                            {formatCurrency(liveDifference, settings.currency_symbol)}
                          </div>
                        </div>
                      </div>
                    </div>
                  );
                })()}

                {/* 4. Reconciliation Notes */}
                <div className="form-group">
                  <label className="form-label">Reconciliation Notes / Bank Reference</label>
                  <textarea
                    rows={2}
                    disabled={selectedClosingForReconcile.closing.status === 'approved'}
                    value={reconciliationNotes}
                    onChange={(e) => setReconciliationNotes(e.target.value)}
                    placeholder="e.g. Matched with Zenith Bank corporate statement session 99210"
                    className="form-textarea"
                  />
                </div>
              </div>

              <div className="modal-footer">
                <button
                  type="button"
                  onClick={() => setSelectedClosingForReconcile(null)}
                  className="btn btn-secondary"
                >
                  {selectedClosingForReconcile.closing.status === 'approved' ? 'Close' : 'Cancel'}
                </button>
                {selectedClosingForReconcile.closing.status !== 'approved' && (
                  <button
                    type="submit"
                    disabled={isReconciling}
                    className="btn btn-primary"
                    style={{ gap: '0.4rem' }}
                  >
                    {isReconciling ? <Loader2 size={14} className="spin" /> : <Check size={14} />}
                    <span>{isReconciling ? 'Reconciling...' : 'Submit Reconciliation'}</span>
                  </button>
                )}
              </div>
            </form>
          </div>
        </div>
      )}
    </div>
  );
};
