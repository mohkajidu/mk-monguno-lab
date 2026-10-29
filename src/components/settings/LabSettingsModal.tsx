import React, { useState } from 'react';
import { Settings, Save, X, AlertCircle } from 'lucide-react';
import { store } from '../../lib/store';
import type { LabSettings } from '../../types';

interface LabSettingsModalProps {
  isOpen: boolean;
  onClose: () => void;
}

export const LabSettingsModal: React.FC<LabSettingsModalProps> = ({ isOpen, onClose }) => {
  const current = store.getSettings();
  const [labName, setLabName] = useState(current.lab_name);
  const [tagline, setTagline] = useState(current.lab_tagline || '');
  const [address, setAddress] = useState(current.lab_address || '');
  const [phone, setPhone] = useState(current.lab_phone || '');
  const [email, setEmail] = useState(current.lab_email || '');
  const [prefix, setPrefix] = useState(current.patient_number_prefix);
  const [currencySymbol, setCurrencySymbol] = useState(current.currency_symbol);
  const [cutoffHour, setCutoffHour] = useState(String(current.business_day_cutoff_hour));
  const [error, setError] = useState<string | null>(null);
  const [saved, setSaved] = useState(false);

  if (!isOpen) return null;

  const handleSave = (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    const cutoff = parseInt(cutoffHour, 10);
    if (isNaN(cutoff) || cutoff < 0 || cutoff > 23) {
      setError('Business day cutoff hour must be between 0 and 23.');
      return;
    }
    try {
      store.updateSettings({
        lab_name: labName.trim(),
        lab_tagline: tagline.trim() || undefined,
        lab_address: address.trim() || undefined,
        lab_phone: phone.trim() || undefined,
        lab_email: email.trim() || undefined,
        patient_number_prefix: prefix.trim().toUpperCase(),
        currency_symbol: currencySymbol.trim(),
        business_day_cutoff_hour: cutoff,
      } as Partial<LabSettings>);
      setSaved(true);
      setTimeout(() => setSaved(false), 2000);
    } catch (err: unknown) {
      setError(err instanceof Error ? err.message : 'Failed to save settings.');
    }
  };

  return (
    <div className="modal-overlay" onClick={onClose}>
      <div className="modal-content" style={{ maxWidth: '600px' }} onClick={(e) => e.stopPropagation()}>
        <div className="modal-header">
          <div style={{ display: 'flex', alignItems: 'center', gap: '0.6rem' }}>
            <Settings size={18} style={{ color: 'var(--cyan-accent)' }} />
            <h3 style={{ fontSize: '1.15rem', fontWeight: 700 }}>Laboratory System Configuration</h3>
          </div>
          <button onClick={onClose} className="btn btn-secondary btn-sm">
            <X size={15} />
          </button>
        </div>

        <form onSubmit={handleSave}>
          <div className="modal-body">
            {error && (
              <div
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '0.5rem',
                  padding: '0.65rem',
                  background: 'var(--rose-subtle)',
                  color: 'var(--rose-danger)',
                  borderRadius: 'var(--radius-sm)',
                  fontSize: '0.85rem',
                  marginBottom: '1rem',
                }}
              >
                <AlertCircle size={16} />
                <span>{error}</span>
              </div>
            )}

            <div
              style={{
                fontSize: '0.75rem',
                fontWeight: 700,
                color: 'var(--text-muted)',
                textTransform: 'uppercase',
                letterSpacing: '0.05em',
                marginBottom: '0.85rem',
                paddingBottom: '0.5rem',
                borderBottom: '1px solid var(--border-light)',
              }}
            >
              Laboratory Identity & Branding
            </div>

            <div className="form-group">
              <label className="form-label">Laboratory Name *</label>
              <input
                type="text"
                required
                value={labName}
                onChange={(e) => setLabName(e.target.value)}
                className="form-input"
              />
            </div>

            <div className="form-group">
              <label className="form-label">Laboratory Tagline / Subtitle</label>
              <input
                type="text"
                value={tagline}
                onChange={(e) => setTagline(e.target.value)}
                className="form-input"
                placeholder="Precision Diagnostics & Clinical Pathology Services"
              />
            </div>

            <div className="form-group">
              <label className="form-label">Address</label>
              <input
                type="text"
                value={address}
                onChange={(e) => setAddress(e.target.value)}
                className="form-input"
              />
            </div>

            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '1rem' }}>
              <div className="form-group">
                <label className="form-label">Phone</label>
                <input
                  type="text"
                  value={phone}
                  onChange={(e) => setPhone(e.target.value)}
                  className="form-input"
                />
              </div>
              <div className="form-group">
                <label className="form-label">Email</label>
                <input
                  type="email"
                  value={email}
                  onChange={(e) => setEmail(e.target.value)}
                  className="form-input"
                />
              </div>
            </div>

            <div
              style={{
                fontSize: '0.75rem',
                fontWeight: 700,
                color: 'var(--text-muted)',
                textTransform: 'uppercase',
                letterSpacing: '0.05em',
                marginBottom: '0.85rem',
                marginTop: '1.25rem',
                paddingBottom: '0.5rem',
                borderBottom: '1px solid var(--border-light)',
              }}
            >
              Operational Configuration
            </div>

            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr 1fr', gap: '1rem' }}>
              <div className="form-group">
                <label className="form-label">Patient No. Prefix</label>
                <input
                  type="text"
                  value={prefix}
                  onChange={(e) => setPrefix(e.target.value)}
                  className="form-input"
                  placeholder="MKM"
                />
              </div>
              <div className="form-group">
                <label className="form-label">Currency Symbol</label>
                <input
                  type="text"
                  value={currencySymbol}
                  onChange={(e) => setCurrencySymbol(e.target.value)}
                  className="form-input"
                  placeholder="₦"
                />
              </div>
              <div className="form-group">
                <label className="form-label">Business Day Cutoff Hour (0–23)</label>
                <input
                  type="number"
                  min="0"
                  max="23"
                  value={cutoffHour}
                  onChange={(e) => setCutoffHour(e.target.value)}
                  className="form-input"
                  placeholder="0 = midnight"
                />
              </div>
            </div>

            <div
              style={{
                padding: '0.75rem',
                background: 'var(--cyan-subtle)',
                borderRadius: 'var(--radius-sm)',
                fontSize: '0.8rem',
                color: 'var(--cyan-accent)',
                border: '1px solid rgba(6, 182, 212, 0.3)',
              }}
            >
              <strong>Patient Number Format:</strong>{' '}
              {prefix.trim().toUpperCase() || 'MKM'}-{new Date(current.created_at || '2026-01-01').getFullYear()}-XXXX (sequential from next registered patient)
            </div>
          </div>

          <div className="modal-footer">
            <button type="button" onClick={onClose} className="btn btn-secondary">
              Cancel
            </button>
            <button type="submit" className="btn btn-primary">
              <Save size={15} />
              <span>{saved ? 'Saved!' : 'Save Configuration'}</span>
            </button>
          </div>
        </form>
      </div>
    </div>
  );
};
