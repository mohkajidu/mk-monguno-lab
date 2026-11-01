import React, { useState, useEffect } from 'react';
import { X, CheckCircle, AlertCircle, Lock } from 'lucide-react';
import { store } from '../../lib/store';
import { getBusinessDate, formatCurrency } from '../../lib/calculations';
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
  const [submittedClosing, setSubmittedClosing] = useState<DailyClosing | null>(null);

  const businessDate = getBusinessDate(store.getSettings().business_day_cutoff_hour);
  const currencySymbol = store.getSettings().currency_symbol;

  useEffect(() => {
    if (isOpen && currentStaff) {
      const existing = store.getClosingForStaffAndDate(currentStaff.id, businessDate);
      if (existing) {
        setSubmittedClosing(existing);
      } else {
        setSubmittedClosing(null);
        setCashInput('');
        setError(null);
      }
    }
  }, [isOpen, currentStaff, businessDate]);

  if (!isOpen) return null;

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);

    const cash = parseFloat(cashInput);
    if (isNaN(cash) || cash < 0) {
      setError('Please enter a valid, non-negative cash amount.');
      return;
    }

    try {
      setIsSubmitting(true);
      // Staff submits only physical cash; transfer amount is zero/omitted
      const res = await store.submitDailyClosing(cash, 0);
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
        style={{ maxWidth: '440px' }}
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
                Your physical cash declaration for business day <strong>{submittedClosing.business_date}</strong> has
                been securely recorded with the laboratory financial office.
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
                  gap: '0.65rem',
                }}
              >
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span style={{ color: 'var(--text-secondary)' }}>Staff Name:</span>
                  <span style={{ fontWeight: 600 }}>{currentStaff?.full_name}</span>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span style={{ color: 'var(--text-secondary)' }}>Business Date:</span>
                  <span style={{ fontWeight: 600 }}>{submittedClosing.business_date}</span>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between', borderTop: '1px solid var(--border-light)', paddingTop: '0.5rem' }}>
                  <span style={{ color: 'var(--text-secondary)', fontWeight: 600 }}>Physical Cash Submitted:</span>
                  <span style={{ fontWeight: 800, color: 'var(--emerald-accent)', fontFamily: 'var(--font-mono)', fontSize: '1.05rem' }}>
                    {formatCurrency(submittedClosing.physical_cash_submitted, currencySymbol)}
                  </span>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span style={{ color: 'var(--text-secondary)' }}>Submission Time:</span>
                  <span style={{ fontFamily: 'var(--font-mono)', fontSize: '0.78rem' }}>
                    {new Date(submittedClosing.submitted_at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}
                  </span>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <span style={{ color: 'var(--text-secondary)' }}>Status:</span>
                  <span className="badge badge-success" style={{ textTransform: 'capitalize' }}>
                    {submittedClosing.status === 'approved' ? 'Verified by Supervisor' : 'Submitted for Verification'}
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
                  Physical Cash Submission
                </h2>
                <p style={{ fontSize: '0.85rem', color: 'var(--text-muted)', marginTop: '0.25rem' }}>
                  Count your physical cash on hand at the end of the shift and enter the exact total below.
                </p>
              </div>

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

              {/* Physical Cash Input Only */}
              <div className="form-group" style={{ marginBottom: '1.5rem' }}>
                <label className="form-label" style={{ fontWeight: 600, fontSize: '0.85rem' }}>
                  Physical Cash on Hand ({currencySymbol})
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
                      fontSize: '1.25rem',
                      fontWeight: 700,
                      textAlign: 'left',
                      fontFamily: 'var(--font-mono)',
                    }}
                  />
                </div>
                <div style={{ fontSize: '0.75rem', color: 'var(--text-muted)', marginTop: '0.4rem' }}>
                  Enter total physical currency notes and coins collected.
                </div>
              </div>

              <div style={{ display: 'flex', flexDirection: 'column', gap: '0.5rem' }}>
                <button
                  type="submit"
                  disabled={isSubmitting || !cashInput}
                  className="btn btn-primary btn-lg"
                  style={{ width: '100%', fontWeight: 700 }}
                >
                  {isSubmitting ? 'Recording Submission...' : 'Submit Physical Cash'}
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
