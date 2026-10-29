import React, { useState } from 'react';
import {
  Plus,
  Edit2,
  PowerOff,
  Power,
  ShieldAlert,
  User,
  X,
} from 'lucide-react';
import { store } from '../../lib/store';
import type { StaffProfile, StaffRole } from '../../types';

interface StaffFormProps {
  onSubmit: (e: React.FormEvent) => void;
  submitLabel: string;
  isEdit?: boolean;
  formError: string | null;
  email: string;
  setEmail: (val: string) => void;
  fullName: string;
  setFullName: (val: string) => void;
  phone: string;
  setPhone: (val: string) => void;
  role: StaffRole;
  setRole: (val: StaffRole) => void;
  canEnterResults: boolean;
  setCanEnterResults: (val: boolean) => void;
  canReviewResults: boolean;
  setCanReviewResults: (val: boolean) => void;
  onCancel: () => void;
}

const StaffForm: React.FC<StaffFormProps> = ({
  onSubmit,
  submitLabel,
  isEdit = false,
  formError,
  email,
  setEmail,
  fullName,
  setFullName,
  phone,
  setPhone,
  role,
  setRole,
  canEnterResults,
  setCanEnterResults,
  canReviewResults,
  setCanReviewResults,
  onCancel,
}) => (
  <form onSubmit={onSubmit}>
    <div className="modal-body">
      {formError && (
        <div
          style={{
            padding: '0.65rem',
            background: 'var(--rose-subtle)',
            color: 'var(--rose-danger)',
            borderRadius: 'var(--radius-sm)',
            fontSize: '0.85rem',
            marginBottom: '1rem',
          }}
        >
          {formError}
        </div>
      )}

      {!isEdit && (
        <div className="form-group">
          <label className="form-label">Email Address *</label>
          <input
            type="email"
            required
            autoFocus
            placeholder="e.g. staffmember@lab.org"
            value={email}
            onChange={(e) => setEmail(e.target.value)}
            className="form-input"
          />
        </div>
      )}

      <div className="form-group">
        <label className="form-label">Full Name *</label>
        <input
          type="text"
          required
          placeholder="e.g. Aisha Mohammed Bukar"
          value={fullName}
          onChange={(e) => setFullName(e.target.value)}
          className="form-input"
        />
      </div>

      <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '1rem' }}>
        <div className="form-group">
          <label className="form-label">System Role *</label>
          <select
            value={role}
            onChange={(e) => setRole(e.target.value as StaffRole)}
            className="form-select"
          >
            <option value="normal_user">Normal Staff (Cashier / Tech)</option>
            <option value="superuser">Superuser (Laboratory Director)</option>
          </select>
        </div>
        <div className="form-group">
          <label className="form-label">Contact Phone</label>
          <input
            type="tel"
            placeholder="+234 803 000 0000"
            value={phone}
            onChange={(e) => setPhone(e.target.value)}
            className="form-input"
          />
        </div>
      </div>

      <div
        style={{
          borderTop: '1px solid var(--border-light)',
          paddingTop: '1rem',
          marginTop: '0.5rem',
        }}
      >
        <div style={{ fontSize: '0.85rem', fontWeight: 700, marginBottom: '0.75rem' }}>
          Clinical Laboratory Permissions
        </div>
        <label
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: '0.6rem',
            fontSize: '0.85rem',
            marginBottom: '0.65rem',
            cursor: 'pointer',
          }}
        >
          <input
            type="checkbox"
            checked={canEnterResults}
            onChange={(e) => setCanEnterResults(e.target.checked)}
          />
          <span>Can Enter Specimen Results (Lab Technician / Analyst)</span>
        </label>
        <label
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: '0.6rem',
            fontSize: '0.85rem',
            cursor: 'pointer',
          }}
        >
          <input
            type="checkbox"
            checked={canReviewResults}
            onChange={(e) => setCanReviewResults(e.target.checked)}
          />
          <span>Can Review & Release Results (Medical Laboratory Scientist)</span>
        </label>
      </div>
    </div>
    <div className="modal-footer">
      <button
        type="button"
        onClick={onCancel}
        className="btn btn-secondary"
      >
        Cancel
      </button>
      <button type="submit" className="btn btn-primary">
        {submitLabel}
      </button>
    </div>
  </form>
);

export const StaffManager: React.FC = () => {
  const currentStaff = store.getCurrentStaff();
  const [staffList, setStaffList] = useState<StaffProfile[]>(store.getStaffMembers());

  const [isAddOpen, setIsAddOpen] = useState(false);
  const [editStaff, setEditStaff] = useState<StaffProfile | null>(null);

  // Form State
  const [email, setEmail] = useState('');
  const [fullName, setFullName] = useState('');
  const [role, setRole] = useState<StaffRole>('normal_user');
  const [phone, setPhone] = useState('');
  const [canEnterResults, setCanEnterResults] = useState(false);
  const [canReviewResults, setCanReviewResults] = useState(false);
  const [formError, setFormError] = useState<string | null>(null);

  const refreshList = () => setStaffList(store.getStaffMembers());

  const handleOpenAdd = () => {
    setEmail('');
    setFullName('');
    setRole('normal_user');
    setPhone('');
    setCanEnterResults(false);
    setCanReviewResults(false);
    setFormError(null);
    setIsAddOpen(true);
  };

  const handleOpenEdit = (s: StaffProfile) => {
    setEmail(s.email);
    setFullName(s.full_name);
    setRole(s.role);
    setPhone(s.phone || '');
    setCanEnterResults(s.can_enter_results);
    setCanReviewResults(s.can_review_results);
    setFormError(null);
    setEditStaff(s);
  };

  const handleCreateStaff = (e: React.FormEvent) => {
    e.preventDefault();
    setFormError(null);
    try {
      store.createStaffMember({
        email: email.trim(),
        full_name: fullName.trim(),
        role,
        phone: phone.trim() || undefined,
        is_active: true,
        can_enter_results: canEnterResults,
        can_review_results: canReviewResults,
      });
      setIsAddOpen(false);
      refreshList();
    } catch (err: unknown) {
      setFormError(err instanceof Error ? err.message : 'Failed to create staff account.');
    }
  };

  const handleUpdateStaff = (e: React.FormEvent) => {
    e.preventDefault();
    if (!editStaff) return;
    setFormError(null);
    try {
      store.updateStaffMember(editStaff.id, {
        full_name: fullName.trim(),
        role,
        phone: phone.trim() || undefined,
        can_enter_results: canEnterResults,
        can_review_results: canReviewResults,
      });
      setEditStaff(null);
      refreshList();
    } catch (err: unknown) {
      setFormError(err instanceof Error ? err.message : 'Failed to update staff account.');
    }
  };

  const handleToggleActive = (s: StaffProfile) => {
    try {
      if (s.is_active) {
        store.deactivateStaffMember(s.id);
      } else {
        store.updateStaffMember(s.id, { is_active: true });
      }
      refreshList();
    } catch (err: unknown) {
      alert(err instanceof Error ? err.message : 'Action failed.');
    }
  };

  return (
    <div style={{ padding: '1.5rem', maxWidth: '1100px', margin: '0 auto' }}>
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
          <h2 style={{ fontSize: '1.5rem', fontWeight: 800 }}>Staff Account Management</h2>
          <p style={{ color: 'var(--text-secondary)', fontSize: '0.875rem' }}>
            Create, configure, and manage laboratory staff accounts and laboratory workflow permissions.
          </p>
        </div>
        <button onClick={handleOpenAdd} className="btn btn-primary">
          <Plus size={16} />
          <span>Create Staff Account</span>
        </button>
      </div>

      <div className="glass-panel" style={{ overflow: 'hidden' }}>
        <div className="table-responsive">
          <table className="data-table">
            <thead>
              <tr>
                <th>Staff Member</th>
                <th>Role</th>
                <th>Phone</th>
                <th>Laboratory Permissions</th>
                <th>Status</th>
                <th>Actions</th>
              </tr>
            </thead>
            <tbody>
              {staffList.map((s) => (
                <tr key={s.id}>
                  <td>
                    <div style={{ fontWeight: 700 }}>{s.full_name}</div>
                    <div style={{ fontSize: '0.75rem', color: 'var(--text-muted)' }}>{s.email}</div>
                  </td>
                  <td>
                    <span className={`role-badge ${s.role === 'superuser' ? 'superuser' : 'normal'}`}>
                      {s.role === 'superuser' ? (
                        <>
                          <ShieldAlert size={11} /> Admin
                        </>
                      ) : (
                        <>
                          <User size={11} /> Staff
                        </>
                      )}
                    </span>
                  </td>
                  <td style={{ fontSize: '0.85rem' }}>{s.phone || '—'}</td>
                  <td>
                    <div style={{ display: 'flex', gap: '0.4rem', flexWrap: 'wrap' }}>
                      {s.can_enter_results && (
                        <span className="badge badge-info" style={{ fontSize: '0.7rem' }}>
                          Result Entry
                        </span>
                      )}
                      {s.can_review_results && (
                        <span className="badge badge-success" style={{ fontSize: '0.7rem' }}>
                          Review & Release
                        </span>
                      )}
                      {!s.can_enter_results && !s.can_review_results && s.role !== 'superuser' && (
                        <span className="badge badge-neutral" style={{ fontSize: '0.7rem' }}>
                          Registration & Billing Only
                        </span>
                      )}
                      {s.role === 'superuser' && (
                        <span className="badge badge-neutral" style={{ fontSize: '0.7rem' }}>
                          Full Access
                        </span>
                      )}
                    </div>
                  </td>
                  <td>
                    <span className={`badge ${s.is_active ? 'badge-success' : 'badge-danger'}`}>
                      {s.is_active ? 'Active' : 'Deactivated'}
                    </span>
                  </td>
                  <td>
                    <div style={{ display: 'flex', gap: '0.4rem' }}>
                      <button
                        onClick={() => handleOpenEdit(s)}
                        className="btn btn-secondary btn-sm"
                        disabled={s.id === currentStaff?.id && s.role === 'superuser'}
                      >
                        <Edit2 size={13} />
                        <span>Edit</span>
                      </button>
                      <button
                        onClick={() => handleToggleActive(s)}
                        className={`btn btn-sm ${s.is_active ? 'btn-danger' : 'btn-secondary'}`}
                        disabled={s.id === currentStaff?.id}
                        title={s.is_active ? 'Deactivate account (preserves all history)' : 'Re-activate account'}
                      >
                        {s.is_active ? <PowerOff size={13} /> : <Power size={13} />}
                        <span>{s.is_active ? 'Deactivate' : 'Activate'}</span>
                      </button>
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </div>

      {/* Add Staff Modal */}
      {isAddOpen && (
        <div className="modal-overlay" onClick={() => setIsAddOpen(false)}>
          <div className="modal-content" onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3 style={{ fontSize: '1.15rem', fontWeight: 700 }}>Create New Staff Account</h3>
              <button onClick={() => setIsAddOpen(false)} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>
            <StaffForm
              onSubmit={handleCreateStaff}
              submitLabel="Create Account"
              formError={formError}
              email={email}
              setEmail={setEmail}
              fullName={fullName}
              setFullName={setFullName}
              phone={phone}
              setPhone={setPhone}
              role={role}
              setRole={setRole}
              canEnterResults={canEnterResults}
              setCanEnterResults={setCanEnterResults}
              canReviewResults={canReviewResults}
              setCanReviewResults={setCanReviewResults}
              onCancel={() => setIsAddOpen(false)}
            />
          </div>
        </div>
      )}

      {/* Edit Staff Modal */}
      {editStaff && (
        <div className="modal-overlay" onClick={() => setEditStaff(null)}>
          <div className="modal-content" onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3 style={{ fontSize: '1.15rem', fontWeight: 700 }}>
                Edit Staff — {editStaff.full_name}
              </h3>
              <button onClick={() => setEditStaff(null)} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>
            <StaffForm
              onSubmit={handleUpdateStaff}
              submitLabel="Save Changes"
              isEdit
              formError={formError}
              email={email}
              setEmail={setEmail}
              fullName={fullName}
              setFullName={setFullName}
              phone={phone}
              setPhone={setPhone}
              role={role}
              setRole={setRole}
              canEnterResults={canEnterResults}
              setCanEnterResults={setCanEnterResults}
              canReviewResults={canReviewResults}
              setCanReviewResults={setCanReviewResults}
              onCancel={() => setEditStaff(null)}
            />
          </div>
        </div>
      )}
    </div>
  );
};
