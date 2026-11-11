import React, { useState, useEffect } from 'react';
import { X, CheckCircle, AlertCircle, Lock, PlusCircle, History } from 'lucide-react';
import { store } from '../../lib/store';
import { getBusinessDate, formatCurrency, sumMoney } from '../../lib/calculations';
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
  const [error, setError] = useState<string | null>(null);
  const [isSubmitting, setIsSubmitting] = useState(false);
  const [lastSubmitted, setLastSubmitted] = useState<DailyClosing | null>(null);
  const [showSuccessView, setShowSuccessView] = useState(false);

  const businessDate = getBusinessDate(store.getSettings().business_day_cutoff_hour);
  const currencySymbol = store.getSettings().currency_symbol;

  const staffClosingsToday = currentStaff
    ? store.getClosingsForStaffAndDate(currentStaff.id, businessDate)
    : [];

  const cumulativeSubmitted = sumMoney(...staffClosingsToday.map((c) => c.physical_cash_submitted));

  useEffect(() => {
    if (isOpen) {
      setCashInput('');
      setError(null);
      setShowSuccessView(false);
    }
  }, [isOpen]);

  if (!isOpen) return null;

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);

    if (cashInput.trim() === '') {
      setError('Please enter a cash amount (enter 0 if no physical cash was collected).');
      return;
    }

    const cash = parseFloat(cashInput);
    if (isNaN(cash) || cash < 0) {
      setError('Physical cash amount cannot be negative or invalid.');
      return;
    }

    try {
      setIsSubmitting(true);
      const res = await store.submitDailyClosing(cash, 0);
      setLastSubmitted(res);
      setShowSuccessView(true);
      setCashInput('');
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
        style={{ maxWidth: '480px' }}
        onClick={(e) => e.stopPropagation()}
      >
        <div className="modal-header">
          <div style={{ display: 'flex', alignItems: 'center', gap: '0.6rem' }}>
            <Lock size={18} style={{ color: 'var(--emerald-accent)' }} />
            <h3 style={{ fontSize: '1.05rem', fontWeight: 700 }}>
              Staff Cash Closing — Option A (Additional Cash)
            </h3>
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
          {showSuccessView && lastSubmitted ? (
            <div style={{ textAlign: 'center', padding: '1rem 0.25rem' }}>
              <div
                style={{
                  width: '52px',
                  height: '52px',
                  borderRadius: '50%',
                  background: 'var(--emerald-subtle)',
                  color: 'var(--emerald-accent)',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  margin: '0 auto 0.75rem',
                  border: '1px solid var(--emerald-border)',
                }}
              >
                <CheckCircle size={28} />
              </div>
              <h4 style={{ fontSize: '1.15rem', fontWeight: 700, marginBottom: '0.25rem' }}>
                Additional Cash Recorded
              </h4>
              <p style={{ color: 'var(--text-secondary)', fontSize: '0.85rem', marginBottom: '1rem' }}>
                Your incremental cash submission has been recorded. Previous submissions are preserved.
              </p>

              <div
                className="glass-panel"
                style={{
                  padding: '1rem',
                  textAlign: 'left',
                  fontSize: '0.85rem',
                  marginBottom: '1.25rem',
                  display: 'flex',
                  flexDirection: 'column',
                  gap: '0.5rem',
                }}
              >
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span style={{ color: 'var(--text-secondary)' }}>Staff Name:</span>
                  <span style={{ fontWeight: 600 }}>{currentStaff?.full_name}</span>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span style={{ color: 'var(--text-secondary)' }}>Business Date:</span>
                  <span style={{ fontWeight: 600 }}>{lastSubmitted.business_date}</span>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between', borderTop: '1px solid var(--border-light)', paddingTop: '0.5rem' }}>
                  <span style={{ color: 'var(--text-secondary)', fontWeight: 600 }}>This Submission (Additional Cash):</span>
                  <span style={{ fontWeight: 800, color: 'var(--emerald-accent)', fontFamily: 'var(--font-mono)' }}>
                    +{formatCurrency(lastSubmitted.physical_cash_submitted, currencySymbol)}
                  </span>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span style={{ color: 'var(--text-secondary)', fontWeight: 600 }}>Cumulative Submitted Today:</span>
                  <span style={{ fontWeight: 900, color: 'var(--cyan-accent)', fontFamily: 'var(--font-mono)', fontSize: '1rem' }}>
                    {formatCurrency(cumulativeSubmitted, currencySymbol)}
                  </span>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span style={{ color: 'var(--text-secondary)' }}>Submission Time:</span>
                  <span style={{ fontFamily: 'var(--font-mono)', fontSize: '0.78rem' }}>
                    {new Date(lastSubmitted.submitted_at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}
                  </span>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span style={{ color: 'var(--text-secondary)' }}>Submission ID:</span>
                  <span style={{ fontFamily: 'var(--font-mono)', fontSize: '0.72rem', color: 'var(--text-muted)' }}>
                    {lastSubmitted.id.slice(0, 13)}...
                  </span>
                </div>
              </div>

              <div style={{ display: 'flex', gap: '0.5rem' }}>
                <button
                  type="button"
                  onClick={() => setShowSuccessView(false)}
                  className="btn btn-secondary"
                  style={{ flex: 1, display: 'inline-flex', alignItems: 'center', justifyContent: 'center', gap: '0.35rem' }}
                >
                  <PlusCircle size={15} />
                  <span>Submit Another</span>
                </button>
                <button
                  type="button"
                  onClick={onClose}
                  className="btn btn-primary"
                  style={{ flex: 1 }}
                >
                  Done
                </button>
              </div>
            </div>
          ) : (
            <form onSubmit={handleSubmit}>
              <div style={{ textAlign: 'center', marginBottom: '1rem', paddingTop: '0.25rem' }}>
                <p style={{ fontSize: '0.78rem', color: 'var(--text-secondary)', textTransform: 'uppercase', letterSpacing: '0.05em', marginBottom: '0.2rem' }}>
                  Business Date — {businessDate}
                </p>
                <h2 style={{ fontSize: '1.25rem', fontWeight: 800, color: 'var(--text-primary)' }}>
                  Submit Additional Physical Cash
                </h2>
                <p style={{ fontSize: '0.82rem', color: 'var(--text-muted)', marginTop: '0.2rem' }}>
                  Every submission represents only the additional physical cash received since your previous submission.
                </p>
              </div>

              {/* Previous Submissions History for Today */}
              {staffClosingsToday.length > 0 && (
                <div
                  style={{
                    background: 'var(--bg-input)',
                    border: '1px solid var(--border-light)',
                    borderRadius: 'var(--radius-md)',
                    padding: '0.75rem 1rem',
                    marginBottom: '1rem',
                  }}
                >
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '0.5rem' }}>
                    <span style={{ fontSize: '0.75rem', fontWeight: 700, color: 'var(--text-secondary)', display: 'flex', alignItems: 'center', gap: '0.35rem', textTransform: 'uppercase' }}>
                      <History size={13} />
                      Today's Submissions ({staffClosingsToday.length})
                    </span>
                    <span style={{ fontSize: '0.85rem', fontWeight: 800, color: 'var(--cyan-accent)', fontFamily: 'var(--font-mono)' }}>
                      Total: {formatCurrency(cumulativeSubmitted, currencySymbol)}
                    </span>
                  </div>

                  <div style={{ maxHeight: '110px', overflowY: 'auto', display: 'flex', flexDirection: 'column', gap: '0.35rem' }}>
                    {staffClosingsToday.map((c, i) => (
                      <div
                        key={c.id}
                        style={{
                          display: 'flex',
                          justifyContent: 'space-between',
                          fontSize: '0.78rem',
                          padding: '0.25rem 0.4rem',
                          background: 'var(--bg-elevated)',
                          borderRadius: 'var(--radius-sm)',
                        }}
                      >
                        <span style={{ color: 'var(--text-secondary)' }}>
                          #{staffClosingsToday.length - i} • {new Date(c.submitted_at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}
                        </span>
                        <span style={{ fontWeight: 700, color: 'var(--emerald-accent)', fontFamily: 'var(--font-mono)' }}>
                          +{formatCurrency(c.physical_cash_submitted, currencySymbol)}
                        </span>
                      </div>
                    ))}
                  </div>
                </div>
              )}

              {error && (
                <div
                  className="badge-danger"
                  style={{
                    padding: '0.65rem 0.85rem',
                    borderRadius: 'var(--radius-md)',
                    marginBottom: '1rem',
                    display: 'flex',
                    alignItems: 'center',
                    gap: '0.5rem',
                    fontSize: '0.8rem',
                  }}
                >
                  <AlertCircle size={15} style={{ flexShrink: 0 }} />
                  <span>{error}</span>
                </div>
              )}

              {/* Physical Cash Input (Option A: Incremental Amount) */}
              <div className="form-group" style={{ marginBottom: '1.25rem' }}>
                <label className="form-label" style={{ fontWeight: 600, fontSize: '0.85rem' }}>
                  Additional Cash Received Since Last Submission ({currencySymbol}) *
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
                    placeholder="0.00"
                    value={cashInput}
                    onChange={(e) => setCashInput(e.target.value)}
                    autoFocus
                    required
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
                <div style={{ fontSize: '0.75rem', color: 'var(--text-muted)', marginTop: '0.4rem' }}>
                  Enter strictly the additional cash on hand to submit now. It will be added to your cumulative total of {formatCurrency(cumulativeSubmitted, currencySymbol)}.
                </div>
              </div>

              <div style={{ display: 'flex', flexDirection: 'column', gap: '0.5rem' }}>
                <button
                  type="submit"
                  disabled={isSubmitting || cashInput.trim() === ''}
                  className="btn btn-primary btn-lg"
                  style={{ width: '100%', fontWeight: 700 }}
                >
                  {isSubmitting ? 'Recording Submission...' : 'Submit Additional Cash'}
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
