import React, { useState, useEffect } from 'react';
import { X, CheckCircle, AlertCircle, Lock, TrendingDown, TrendingUp, CheckCircle2 } from 'lucide-react';
import { store } from '../../lib/store';
import {
  getBusinessDate,
  formatCurrency,
  sumMoney,
  subtractMoney,
  calculateExpectedCash,
  calculateExpectedTransfer,
} from '../../lib/calculations';
import type { DailyClosing, StaffProfile } from '../../types';

interface NormalStaffClosingModalProps {
  isOpen: boolean;
  onClose: () => void;
  currentStaff: StaffProfile | null;
}

export const NormalStaffClosingModal: React.FC<NormalStaffClosingModalProps> = ({
  isOpen,
  onClose,
  currentStaff,
}) => {
  const [cashInput, setCashInput] = useState('');
  const [transferInput, setTransferInput] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [isSubmitting, setIsSubmitting] = useState(false);
  const [submittedClosing, setSubmittedClosing] = useState<DailyClosing | null>(null);

  const businessDate = getBusinessDate(store.getSettings().business_day_cutoff_hour);
  const currencySymbol = store.getSettings().currency_symbol;

  useEffect(() => {
    if (isOpen && currentStaff) {
      // Check if user already submitted closing today
      const existing = store.getClosingForStaffAndDate(currentStaff.id, businessDate);
      if (existing) {
        setSubmittedClosing(existing);
      } else {
        setSubmittedClosing(null);
        setCashInput('');
        setTransferInput('');
        setError(null);
      }
    }
  }, [isOpen, currentStaff, businessDate]);

  if (!isOpen) return null;

  // Calculate system recorded sales for this staff member today
  const payments = store.getPayments();
  const recordedCash = calculateExpectedCash(payments, currentStaff?.id || '', businessDate);
  const recordedTransfer = calculateExpectedTransfer(payments, currentStaff?.id || '', businessDate);
  const totalSales = sumMoney(recordedCash, recordedTransfer);

  const numCash = cashInput.trim() === '' ? 0 : parseFloat(cashInput);
  const numTransfer = transferInput.trim() === '' ? 0 : parseFloat(transferInput);
  const validCash = isNaN(numCash) || numCash < 0 ? 0 : numCash;
  const validTransfer = isNaN(numTransfer) || numTransfer < 0 ? 0 : numTransfer;
  const liveTotalReceived = sumMoney(validCash, validTransfer);
  const liveDifference = subtractMoney(liveTotalReceived, totalSales);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);

    const cash = parseFloat(cashInput);
    const transfer = transferInput.trim() === '' ? 0 : parseFloat(transferInput);

    if (isNaN(cash) || cash < 0) {
      setError('Please enter a valid, non-negative cash amount.');
      return;
    }
    if (isNaN(transfer) || transfer < 0) {
      setError('Please enter a valid, non-negative transfer amount.');
      return;
    }

    try {
      setIsSubmitting(true);
      const res = await store.submitDailyClosing(cash, transfer);
      setSubmittedClosing(res);
    } catch (err: unknown) {
      const msg = err instanceof Error ? err.message : 'Failed to submit daily cash closing.';
      setError(msg);
    } finally {
      setIsSubmitting(false);
    }
  };

  return (
    <div className="modal-overlay" onClick={onClose}>
      <div
        className="modal-content"
        style={{ maxWidth: '460px' }}
        onClick={(e) => e.stopPropagation()}
      >
        <div className="modal-header">
          <div style={{ display: 'flex', alignItems: 'center', gap: '0.6rem' }}>
            <Lock size={18} style={{ color: 'var(--emerald-accent)' }} />
            <h3 style={{ fontSize: '1.05rem', fontWeight: 700 }}>Staff Daily Closing</h3>
          </div>
          <button
            onClick={onClose}
            className="btn btn-secondary btn-sm"
            style={{ padding: '0.3rem', borderRadius: 'var(--radius-sm)' }}
          >
            <X size={16} />
          </button>
        </div>

        <div className="modal-body">
          {submittedClosing ? (
            <div style={{ textAlign: 'center', padding: '1.5rem 0.5rem' }}>
              <div
                style={{
                  width: '56px',
                  height: '56px',
                  borderRadius: '50%',
                  background: 'var(--emerald-subtle)',
                  color: 'var(--emerald-accent)',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  margin: '0 auto 1rem',
                  border: '1px solid var(--emerald-border)',
                }}
              >
                <CheckCircle size={32} />
              </div>
              <h4 style={{ fontSize: '1.2rem', fontWeight: 700, marginBottom: '0.4rem' }}>
                Daily Closing Submitted
              </h4>
              <p style={{ color: 'var(--text-secondary)', fontSize: '0.875rem', marginBottom: '1.2rem' }}>
                Your daily closing declaration for business day <strong>{submittedClosing.business_date}</strong> has
                been securely registered with the laboratory financial office.
              </p>
              <div
                className="glass-panel"
                style={{
                  padding: '1rem 1.15rem',
                  textAlign: 'left',
                  fontSize: '0.85rem',
                  marginBottom: '1.5rem',
                  display: 'flex',
                  flexDirection: 'column',
                  gap: '0.55rem',
                }}
              >
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span style={{ color: 'var(--text-secondary)' }}>Staff Name:</span>
                  <span style={{ fontWeight: 600 }}>{currentStaff?.full_name}</span>
                </div>
                {submittedClosing.reconciliation_version == null && submittedClosing.total_sales == null ? (
                  <>
                    <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                      <span style={{ color: 'var(--text-secondary)' }}>Expected Cash:</span>
                      <span style={{ fontWeight: 700, color: 'var(--cyan-accent)', fontFamily: 'var(--font-mono)' }}>
                        {formatCurrency(submittedClosing.expected_cash, currencySymbol)}
                      </span>
                    </div>
                    <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                      <span style={{ color: 'var(--text-secondary)' }}>Actual Cash:</span>
                      <span style={{ fontWeight: 700, color: 'var(--emerald-accent)', fontFamily: 'var(--font-mono)' }}>
                        {formatCurrency(submittedClosing.physical_cash_submitted, currencySymbol)}
                      </span>
                    </div>
                    <div style={{ display: 'flex', justifyContent: 'space-between', borderTop: '1px solid var(--border-light)', paddingTop: '0.45rem' }}>
                      <span style={{ fontWeight: 700, color: 'var(--text-primary)' }}>Cash Discrepancy:</span>
                      <span
                        className={`badge ${
                          submittedClosing.cash_discrepancy < 0
                            ? 'badge-danger'
                            : submittedClosing.cash_discrepancy > 0
                            ? 'badge-warning'
                            : 'badge-success'
                        }`}
                        style={{ fontFamily: 'var(--font-mono)', fontWeight: 800 }}
                      >
                        {formatCurrency(submittedClosing.cash_discrepancy, currencySymbol)}
                      </span>
                    </div>
                  </>
                ) : (
                  <>
                    <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                      <span style={{ color: 'var(--text-secondary)' }}>1. Total Sales:</span>
                      <span style={{ fontWeight: 700, color: 'var(--cyan-accent)', fontFamily: 'var(--font-mono)' }}>
                        {formatCurrency(submittedClosing.total_sales ?? totalSales, currencySymbol)}
                      </span>
                    </div>
                    <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                      <span style={{ color: 'var(--text-secondary)' }}>2. Actual Cash:</span>
                      <span style={{ fontWeight: 700, color: 'var(--emerald-accent)', fontFamily: 'var(--font-mono)' }}>
                        {formatCurrency(submittedClosing.physical_cash_submitted, currencySymbol)}
                      </span>
                    </div>
                    <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                      <span style={{ color: 'var(--text-secondary)' }}>3. Actual Transfer:</span>
                      <span style={{ fontWeight: 700, color: 'var(--purple-accent)', fontFamily: 'var(--font-mono)' }}>
                        {formatCurrency(submittedClosing.transfer_amount_submitted ?? 0, currencySymbol)}
                      </span>
                    </div>
                    <div
                      style={{
                        display: 'flex',
                        justifyContent: 'space-between',
                        borderTop: '1px solid var(--border-light)',
                        paddingTop: '0.45rem',
                      }}
                    >
                      <span style={{ fontWeight: 700, color: 'var(--text-primary)' }}>4. Total Received:</span>
                      <span style={{ fontWeight: 800, color: 'var(--text-primary)', fontSize: '1rem', fontFamily: 'var(--font-mono)' }}>
                        {formatCurrency(
                          submittedClosing.total_received ??
                            sumMoney(
                              submittedClosing.physical_cash_submitted,
                              submittedClosing.transfer_amount_submitted ?? 0
                            ),
                          currencySymbol
                        )}
                      </span>
                    </div>
                    {(() => {
                      const closingTotalReceived =
                        submittedClosing.total_received ??
                        sumMoney(
                          submittedClosing.physical_cash_submitted,
                          submittedClosing.transfer_amount_submitted ?? 0
                        );
                      const closingTotalSales = submittedClosing.total_sales ?? totalSales;
                      const closingDiff =
                        submittedClosing.difference ??
                        subtractMoney(closingTotalReceived, closingTotalSales);
                      return (
                        <div
                          style={{
                            display: 'flex',
                            justifyContent: 'space-between',
                            alignItems: 'center',
                            borderTop: '1px solid var(--border-light)',
                            paddingTop: '0.45rem',
                          }}
                        >
                          <span style={{ fontWeight: 700, color: 'var(--text-primary)' }}>5. Difference:</span>
                          <span
                            className={`badge ${
                              closingDiff < 0
                                ? 'badge-danger'
                                : closingDiff > 0
                                ? 'badge-warning'
                                : 'badge-success'
                            }`}
                            style={{ fontFamily: 'var(--font-mono)', fontWeight: 800, display: 'inline-flex', alignItems: 'center', gap: '0.25rem' }}
                          >
                            {closingDiff < 0 && <TrendingDown size={12} />}
                            {closingDiff > 0 && <TrendingUp size={12} />}
                            {closingDiff === 0 && <CheckCircle2 size={12} />}
                            {closingDiff > 0 ? '+' : ''}
                            {formatCurrency(closingDiff, currencySymbol)}
                          </span>
                        </div>
                      );
                    })()}
                  </>
                )}
                <div style={{ display: 'flex', justifyContent: 'space-between', marginTop: '0.2rem' }}>
                  <span style={{ color: 'var(--text-secondary)' }}>Submission Time:</span>
                  <span style={{ fontFamily: 'var(--font-mono)', fontSize: '0.78rem' }}>
                    {new Date(submittedClosing.submitted_at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}
                  </span>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span style={{ color: 'var(--text-secondary)' }}>Status:</span>
                  <span className="badge badge-success" style={{ textTransform: 'capitalize' }}>
                    {submittedClosing.status === 'approved' ? 'Verified' : submittedClosing.status}
                  </span>
                </div>
              </div>
              <button onClick={onClose} className="btn btn-primary" style={{ width: '100%' }}>
                Done
              </button>
            </div>
          ) : (
            <form onSubmit={handleSubmit}>
              <div style={{ textAlign: 'center', marginBottom: '1.25rem', paddingTop: '0.25rem' }}>
                <p style={{ fontSize: '0.8rem', color: 'var(--text-secondary)', textTransform: 'uppercase', letterSpacing: '0.05em', marginBottom: '0.35rem' }}>
                  Official End of Day Declaration — {businessDate}
                </p>
                <h2 style={{ fontSize: '1.35rem', fontWeight: 800, color: 'var(--text-primary)' }}>
                  Daily Collection Submission
                </h2>
                <p style={{ fontSize: '0.85rem', color: 'var(--text-muted)', marginTop: '0.25rem' }}>
                  Enter your physical cash on hand and verified bank transfer totals.
                </p>
              </div>

              {error && (
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '0.5rem',
                    background: 'var(--rose-subtle)',
                    border: '1px solid rgba(244, 63, 94, 0.3)',
                    color: 'var(--rose-danger)',
                    padding: '0.65rem 0.85rem',
                    borderRadius: 'var(--radius-md)',
                    fontSize: '0.85rem',
                    marginBottom: '1rem',
                  }}
                >
                  <AlertCircle size={16} />
                  <span>{error}</span>
                </div>
              )}

              {/* Cash Input */}
              <div className="form-group" style={{ marginBottom: '1rem' }}>
                <label className="form-label" style={{ fontWeight: 600, fontSize: '0.85rem' }}>
                  Actual Cash Amount ({currencySymbol})
                </label>
                <div style={{ position: 'relative' }}>
                  <span
                    style={{
                      position: 'absolute',
                      left: '0.85rem',
                      top: '50%',
                      transform: 'translateY(-50%)',
                      fontSize: '1.1rem',
                      fontWeight: 700,
                      color: 'var(--emerald-accent)',
                    }}
                  >
                    {currencySymbol}
                  </span>
                  <input
                    type="number"
                    step="0.01"
                    min="0"
                    autoFocus
                    required
                    placeholder="0.00"
                    value={cashInput}
                    onChange={(e) => setCashInput(e.target.value)}
                    className="form-input"
                    style={{
                      paddingLeft: '2.4rem',
                      fontSize: '1.2rem',
                      fontWeight: 700,
                      textAlign: 'left',
                      fontFamily: 'var(--font-mono)',
                    }}
                  />
                </div>
              </div>

              {/* Transfer Input */}
              <div className="form-group" style={{ marginBottom: '1.25rem' }}>
                <label className="form-label" style={{ fontWeight: 600, fontSize: '0.85rem' }}>
                  Actual Transfer Amount ({currencySymbol})
                </label>
                <div style={{ position: 'relative' }}>
                  <span
                    style={{
                      position: 'absolute',
                      left: '0.85rem',
                      top: '50%',
                      transform: 'translateY(-50%)',
                      fontSize: '1.1rem',
                      fontWeight: 700,
                      color: 'var(--purple-accent)',
                    }}
                  >
                    {currencySymbol}
                  </span>
                  <input
                    type="number"
                    step="0.01"
                    min="0"
                    placeholder="0.00"
                    value={transferInput}
                    onChange={(e) => setTransferInput(e.target.value)}
                    className="form-input"
                    style={{
                      paddingLeft: '2.4rem',
                      fontSize: '1.2rem',
                      fontWeight: 700,
                      textAlign: 'left',
                      fontFamily: 'var(--font-mono)',
                    }}
                  />
                </div>
              </div>

              {/* All 5 Figures Live Calculation Card */}
              <div
                className="glass-panel"
                style={{
                  padding: '1rem',
                  marginBottom: '1.25rem',
                  background: 'rgba(255, 255, 255, 0.03)',
                  border: '1px solid var(--border-medium)',
                  display: 'flex',
                  flexDirection: 'column',
                  gap: '0.55rem',
                }}
              >
                <div style={{ fontSize: '0.72rem', fontWeight: 700, color: 'var(--text-muted)', textTransform: 'uppercase', letterSpacing: '0.04em' }}>
                  Automatic Calculation & Reconciliation
                </div>

                {/* 1. Total Sales */}
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', fontSize: '0.85rem' }}>
                  <span style={{ color: 'var(--text-secondary)' }}>1. Total Sales:</span>
                  <span style={{ fontWeight: 700, color: 'var(--cyan-accent)', fontFamily: 'var(--font-mono)' }}>
                    {formatCurrency(totalSales, currencySymbol)}
                  </span>
                </div>

                {/* 2. Actual Cash */}
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', fontSize: '0.85rem' }}>
                  <span style={{ color: 'var(--text-secondary)' }}>2. Cash:</span>
                  <span style={{ fontWeight: 700, color: 'var(--emerald-accent)', fontFamily: 'var(--font-mono)' }}>
                    {formatCurrency(validCash, currencySymbol)}
                  </span>
                </div>

                {/* 3. Actual Transfer */}
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', fontSize: '0.85rem' }}>
                  <span style={{ color: 'var(--text-secondary)' }}>3. Transfer:</span>
                  <span style={{ fontWeight: 700, color: 'var(--purple-accent)', fontFamily: 'var(--font-mono)' }}>
                    {formatCurrency(validTransfer, currencySymbol)}
                  </span>
                </div>

                {/* 4. Total Received */}
                <div
                  style={{
                    display: 'flex',
                    justifyContent: 'space-between',
                    alignItems: 'center',
                    borderTop: '1px solid var(--border-light)',
                    paddingTop: '0.5rem',
                    fontSize: '0.9rem',
                  }}
                >
                  <span style={{ fontWeight: 700, color: 'var(--text-primary)' }}>4. Total Received:</span>
                  <span style={{ fontWeight: 800, color: 'var(--text-primary)', fontFamily: 'var(--font-mono)', fontSize: '1.05rem' }}>
                    {formatCurrency(liveTotalReceived, currencySymbol)}
                  </span>
                </div>

                {/* 5. Difference */}
                <div
                  style={{
                    display: 'flex',
                    justifyContent: 'space-between',
                    alignItems: 'center',
                    borderTop: '1px solid var(--border-light)',
                    paddingTop: '0.5rem',
                  }}
                >
                  <div>
                    <div style={{ fontWeight: 700, fontSize: '0.85rem', color: 'var(--text-primary)' }}>
                      5. Difference:
                    </div>
                    <div style={{ fontSize: '0.68rem', color: 'var(--text-muted)' }}>
                      {liveDifference < 0
                        ? 'Shortage (Received < Sales)'
                        : liveDifference > 0
                        ? 'Surplus (Received > Sales)'
                        : 'Exact Match / Balanced'}
                    </div>
                  </div>
                  <span
                    className={`badge ${
                      liveDifference < 0
                        ? 'badge-danger'
                        : liveDifference > 0
                        ? 'badge-warning'
                        : 'badge-success'
                    }`}
                    style={{ fontFamily: 'var(--font-mono)', fontSize: '0.9rem', fontWeight: 800, display: 'inline-flex', alignItems: 'center', gap: '0.25rem' }}
                  >
                    {liveDifference < 0 && <TrendingDown size={12} />}
                    {liveDifference > 0 && <TrendingUp size={12} />}
                    {liveDifference === 0 && <CheckCircle2 size={12} />}
                    {liveDifference > 0 ? '+' : ''}
                    {formatCurrency(liveDifference, currencySymbol)}
                  </span>
                </div>
              </div>

              <div style={{ display: 'flex', flexDirection: 'column', gap: '0.5rem' }}>
                <button
                  type="submit"
                  disabled={isSubmitting || (!cashInput && !transferInput)}
                  className="btn btn-primary btn-lg"
                  style={{ width: '100%', fontWeight: 700 }}
                >
                  {isSubmitting ? 'Recording Official Submission...' : 'Submit Daily Closing'}
                </button>
                <button
                  type="button"
                  onClick={onClose}
                  className="btn btn-secondary"
                  style={{ width: '100%' }}
                >
                  Cancel
                </button>
              </div>
            </form>
          )}
        </div>
      </div>
    </div>
  );
};
