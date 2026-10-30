import React, { useState } from 'react';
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
} from 'lucide-react';
import { store } from '../../lib/store';
import { formatCurrency, getBusinessDate, calculateExpectedCash, sumMoney } from '../../lib/calculations';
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

  const staffList = store.getStaffMembers().filter((s) => s.is_active);
  const payments = store.getPayments();
  const closings = store.getDailyClosings().filter((c) => c.business_date === selectedDate);

  // Find staff who collected transactions on this date
  const reconciliationData = staffList.map((staff) => {
    const staffPayments = payments.filter(
      (p) => p.receiving_staff_id === staff.id && p.business_date === selectedDate && !p.is_cancelled
    );
    const recordedCash = calculateExpectedCash(payments, staff.id, selectedDate);
    const recordedTransfers = sumMoney(
      ...staffPayments.filter((p) => p.payment_method === 'Transfer').map((p) => p.amount)
    );

    const closing = closings.find((c) => c.staff_id === staff.id);

    return {
      staff,
      hasActivity: staffPayments.length > 0,
      recordedCash,
      recordedTransfers,
      closing,
      status: closing
        ? closing.status
        : staffPayments.length > 0
        ? ('missing' as const)
        : ('idle' as const),
    };
  });

  const totalRecordedCash = sumMoney(...reconciliationData.map((d) => d.recordedCash));
  const totalRecordedTransfers = sumMoney(...reconciliationData.map((d) => d.recordedTransfers));
  const totalCashSubmitted = sumMoney(
    ...reconciliationData.map((d) => d.closing?.physical_cash_submitted || 0)
  );
  const netDiscrepancy = sumMoney(
    ...reconciliationData.filter((d) => d.closing).map((d) => d.closing!.cash_discrepancy)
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
    } catch (err: unknown) {
      setCorrectionError(err instanceof Error ? err.message : 'Correction failed.');
    }
  };

  return (
    <div style={{ padding: '1.5rem', maxWidth: '1300px', margin: '0 auto' }}>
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
            Daily Cash Closing & Reconciliation
          </h2>
          <p style={{ color: 'var(--text-secondary)', fontSize: '0.875rem' }}>
            Administrative verification of physical cash submissions versus system recorded transactions.
          </p>
        </div>

        <div style={{ display: 'flex', alignItems: 'center', gap: '0.75rem' }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: '0.4rem' }}>
            <Calendar size={16} style={{ color: 'var(--cyan-accent)' }} />
            <span style={{ fontSize: '0.85rem', fontWeight: 600, color: 'var(--text-secondary)' }}>
              Business Date:
            </span>
          </div>
          <input
            type="date"
            value={selectedDate}
            onChange={(e) => setSelectedDate(e.target.value)}
            className="form-input"
            style={{ width: '160px', padding: '0.45rem 0.65rem' }}
          />
        </div>
      </div>

      {/* Aggregate Financial Overview Cards */}
      <div
        style={{
          display: 'grid',
          gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 200px), 1fr))',
          gap: '1rem',
          marginBottom: '1.5rem',
        }}
      >
        <div className="glass-panel" style={{ padding: '1.25rem' }}>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '0.5rem' }}>
            <span style={{ fontSize: '0.78rem', color: 'var(--text-secondary)', fontWeight: 600 }}>
              EXPECTED CASH (RECEIPTS)
            </span>
            <DollarSign size={18} style={{ color: 'var(--emerald-accent)' }} />
          </div>
          <div style={{ fontSize: '1.45rem', fontWeight: 800, color: 'var(--emerald-accent)' }}>
            {formatCurrency(totalRecordedCash, settings.currency_symbol)}
          </div>
          <span style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>
            Sum of all cash transactions
          </span>
        </div>

        <div className="glass-panel" style={{ padding: '1.25rem' }}>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '0.5rem' }}>
            <span style={{ fontSize: '0.78rem', color: 'var(--text-secondary)', fontWeight: 600 }}>
              PHYSICAL CASH SUBMITTED
            </span>
            <CheckCircle2 size={18} style={{ color: 'var(--cyan-accent)' }} />
          </div>
          <div style={{ fontSize: '1.45rem', fontWeight: 800, color: 'var(--cyan-accent)' }}>
            {formatCurrency(totalCashSubmitted, settings.currency_symbol)}
          </div>
          <span style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>
            Total cash reported by staff
          </span>
        </div>

        <div className="glass-panel" style={{ padding: '1.25rem' }}>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '0.5rem' }}>
            <span style={{ fontSize: '0.78rem', color: 'var(--text-secondary)', fontWeight: 600 }}>
              NET CASH DISCREPANCY
            </span>
            {netDiscrepancy < 0 ? (
              <TrendingDown size={18} style={{ color: 'var(--rose-danger)' }} />
            ) : netDiscrepancy > 0 ? (
              <TrendingUp size={18} style={{ color: 'var(--amber-warning)' }} />
            ) : (
              <CheckCircle2 size={18} style={{ color: 'var(--emerald-accent)' }} />
            )}
          </div>
          <div
            style={{
              fontSize: '1.45rem',
              fontWeight: 800,
              color:
                netDiscrepancy < 0
                  ? 'var(--rose-danger)'
                  : netDiscrepancy > 0
                  ? 'var(--amber-warning)'
                  : 'var(--emerald-accent)',
            }}
          >
            {formatCurrency(netDiscrepancy, settings.currency_symbol)}
          </div>
          <span style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>
            {netDiscrepancy < 0
              ? 'Cash Shortage Detected'
              : netDiscrepancy > 0
              ? 'Cash Surplus Detected'
              : 'Exact Match / Balanced'}
          </span>
        </div>

        <div className="glass-panel" style={{ padding: '1.25rem' }}>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '0.5rem' }}>
            <span style={{ fontSize: '0.78rem', color: 'var(--text-secondary)', fontWeight: 600 }}>
              RECORDED BANK TRANSFERS
            </span>
            <FileText size={18} style={{ color: 'var(--purple-accent)' }} />
          </div>
          <div style={{ fontSize: '1.45rem', fontWeight: 800, color: 'var(--purple-accent)' }}>
            {formatCurrency(totalRecordedTransfers, settings.currency_symbol)}
          </div>
          <span style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>
            Independent of physical cash
          </span>
        </div>
      </div>

      {/* Staff Breakdown Table */}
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
          <h3 style={{ fontSize: '1.05rem', fontWeight: 700 }}>Individual Staff Closing Status</h3>
          <span style={{ fontSize: '0.8rem', color: 'var(--text-secondary)' }}>
            {closings.length} submitted / {staffList.length} total active staff
          </span>
        </div>

        <div className="table-responsive">
          <table className="data-table">
            <thead>
              <tr>
                <th>Staff Member</th>
                <th>Role</th>
                <th>Recorded Cash</th>
                <th>Submitted Cash</th>
                <th>Discrepancy</th>
                <th>Recorded Transfers</th>
                <th>Submission Time</th>
                <th>Status</th>
                <th>Actions</th>
              </tr>
            </thead>
            <tbody>
              {reconciliationData.map((row) => {
                const closing = row.closing;
                const isShortage = closing && closing.cash_discrepancy < 0;
                const isSurplus = closing && closing.cash_discrepancy > 0;

                return (
                  <tr key={row.staff.id}>
                    <td>
                      <div style={{ fontWeight: 600 }}>{row.staff.full_name}</div>
                      <div style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>
                        {row.staff.email}
                      </div>
                    </td>
                    <td>
                      <span className={`role-badge ${row.staff.role === 'superuser' ? 'superuser' : 'normal'}`}>
                        {row.staff.role === 'superuser' ? 'Superuser' : 'Staff'}
                      </span>
                    </td>
                    <td style={{ fontWeight: 600, color: 'var(--emerald-accent)' }}>
                      {formatCurrency(row.recordedCash, settings.currency_symbol)}
                    </td>
                    <td style={{ fontWeight: 700 }}>
                      {closing ? (
                        formatCurrency(closing.physical_cash_submitted, settings.currency_symbol)
                      ) : (
                        <span style={{ color: 'var(--text-muted)' }}>—</span>
                      )}
                    </td>
                    <td>
                      {closing ? (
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
                          {formatCurrency(closing.cash_discrepancy, settings.currency_symbol)}
                        </span>
                      ) : (
                        <span style={{ color: 'var(--text-muted)' }}>—</span>
                      )}
                    </td>
                    <td style={{ color: 'var(--purple-accent)', fontWeight: 500 }}>
                      {formatCurrency(row.recordedTransfers, settings.currency_symbol)}
                    </td>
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
                    <td>
                      {closing ? (
                        <span
                          className={`badge ${
                            closing.status === 'corrected'
                              ? 'badge-info'
                              : closing.cash_discrepancy !== 0
                              ? 'badge-warning'
                              : 'badge-success'
                          }`}
                        >
                          {closing.status === 'corrected'
                            ? 'Corrected'
                            : closing.cash_discrepancy !== 0
                            ? 'Discrepancy'
                            : 'Submitted'}
                        </span>
                      ) : row.hasActivity ? (
                        <span className="badge badge-danger">
                          <AlertTriangle size={12} />
                          Not Submitted
                        </span>
                      ) : (
                        <span className="badge badge-neutral">No Cash Activity</span>
                      )}
                    </td>
                    <td>
                      {closing && (
                        <button
                          onClick={() => handleOpenCorrection(closing)}
                          className="btn btn-secondary btn-sm"
                          title="Authorize cash correction"
                        >
                          <Edit3 size={13} />
                          <span>Correct</span>
                        </button>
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
    </div>
  );
};
