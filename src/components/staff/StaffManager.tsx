import React, { useState, useEffect, useCallback } from 'react';
import {
  Plus,
  Edit2,
  PowerOff,
  Power,
  ShieldAlert,
  User,
  X,
  Loader2,
  CheckCircle,
  Copy,
  Check,
} from 'lucide-react';
import { store } from '../../lib/store';
import { isSupabaseConfigured } from '../../lib/supabase';
import {
  adminCreateStaff,
  listStaffProfiles,
  updateStaffProfile,
  deactivateStaffProfile,
} from '../../lib/dataAccess';
import type { StaffProfile, StaffRole } from '../../types';

interface StaffFormProps {
  onSubmit: (e: React.FormEvent) => void;
  submitLabel: string;
  isEdit?: boolean;
  isLoading?: boolean;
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
  temporaryPassword?: string;
  setTemporaryPassword?: (val: string) => void;
  onCancel: () => void;
}

const StaffForm: React.FC<StaffFormProps> = ({
  onSubmit,
  submitLabel,
  isEdit = false,
  isLoading = false,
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
  temporaryPassword = '',
  setTemporaryPassword,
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

      {!isEdit && setTemporaryPassword && (
        <div className="form-group">
          <label className="form-label">Initial Temporary Password (Optional)</label>
          <input
            type="password"
            autoComplete="new-password"
            placeholder="Leave empty to auto-generate secure password"
            value={temporaryPassword}
            onChange={(e) => setTemporaryPassword(e.target.value)}
            className="form-input"
          />
          <span style={{ fontSize: '0.72rem', color: 'var(--text-muted)', marginTop: '0.25rem', display: 'block' }}>
            Staff members can establish their own password upon first sign-in using the "Forgot Password?" recovery link.
          </span>
        </div>
      )}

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
        disabled={isLoading}
        className="btn btn-secondary"
      >
        Cancel
      </button>
      <button type="submit" disabled={isLoading} className="btn btn-primary" style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
        {isLoading && <Loader2 size={15} className="spin" />}
        <span>{submitLabel}</span>
      </button>
    </div>
  </form>
);

export const StaffManager: React.FC = () => {
  const currentStaff = store.getCurrentStaff();
  const [staffList, setStaffList] = useState<StaffProfile[]>(store.getStaffMembers());
  const [isLoadingStaff, setIsLoadingStaff] = useState<boolean>(false);
  const [isSubmitting, setIsSubmitting] = useState<boolean>(false);

  const [isAddOpen, setIsAddOpen] = useState(false);
  const [editStaff, setEditStaff] = useState<StaffProfile | null>(null);

  // Form State
  const [email, setEmail] = useState('');
  const [fullName, setFullName] = useState('');
  const [role, setRole] = useState<StaffRole>('normal_user');
  const [phone, setPhone] = useState('');
  const [temporaryPassword, setTemporaryPassword] = useState('');
  const [canEnterResults, setCanEnterResults] = useState(false);
  const [canReviewResults, setCanReviewResults] = useState(false);
  const [formError, setFormError] = useState<string | null>(null);

  // Created Credentials Dialog State
  const [createdCredentialsModal, setCreatedCredentialsModal] = useState<{
    email: string;
    temporary_password?: string;
    full_name: string;
  } | null>(null);
  const [copied, setCopied] = useState<boolean>(false);

  // Authoritative staff list loader from PostgreSQL
  const loadStaff = useCallback(async () => {
    if (!isSupabaseConfigured) {
      setStaffList(store.getStaffMembers());
      return;
    }

    setIsLoadingStaff(true);
    try {
      const { data, error } = await listStaffProfiles();
      if (error) {
        throw error;
      }
      if (data) {
        setStaffList(data);
        store.setStaffMembers(data);
      }
    } catch (err: unknown) {
      console.error('Failed to load database staff list:', err);
    } finally {
      setIsLoadingStaff(false);
    }
  }, []);

  useEffect(() => {
    loadStaff();
  }, [loadStaff]);

  const handleOpenAdd = () => {
    setEmail('');
    setFullName('');
    setRole('normal_user');
    setPhone('');
    setTemporaryPassword('');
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

  const handleCreateStaff = async (e: React.FormEvent) => {
    e.preventDefault();
    setFormError(null);
    setIsSubmitting(true);

    try {
      if (isSupabaseConfigured) {
        const { data, error } = await adminCreateStaff({
          email: email.trim(),
          full_name: fullName.trim(),
          role,
          phone: phone.trim() || undefined,
          can_enter_results: canEnterResults,
          can_review_results: canReviewResults,
          temporary_password: temporaryPassword.trim() || undefined,
        });

        if (error || !data) {
          throw new Error(error?.message || 'Failed to provision staff account.');
        }

        setIsAddOpen(false);
        await loadStaff();

        if (data.credentials?.temporary_password) {
          setCreatedCredentialsModal({
            email: data.credentials.email,
            temporary_password: data.credentials.temporary_password,
            full_name: fullName.trim(),
          });
        }
      } else {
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
        setStaffList(store.getStaffMembers());
      }
    } catch (err: unknown) {
      setFormError(err instanceof Error ? err.message : 'Failed to create staff account.');
    } finally {
      setIsSubmitting(false);
    }
  };

  const handleUpdateStaff = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!editStaff) return;
    setFormError(null);
    setIsSubmitting(true);

    try {
      if (isSupabaseConfigured) {
        const { data, error } = await updateStaffProfile(editStaff.id, {
          full_name: fullName.trim(),
          role,
          phone: phone.trim() || undefined,
          can_enter_results: canEnterResults,
          can_review_results: canReviewResults,
        });

        if (error || !data) {
          throw new Error(error?.message || 'Failed to update staff account.');
        }

        setEditStaff(null);
        await loadStaff();
      } else {
        store.updateStaffMember(editStaff.id, {
          full_name: fullName.trim(),
          role,
          phone: phone.trim() || undefined,
          can_enter_results: canEnterResults,
          can_review_results: canReviewResults,
        });
        setEditStaff(null);
        setStaffList(store.getStaffMembers());
      }
    } catch (err: unknown) {
      setFormError(err instanceof Error ? err.message : 'Failed to update staff account.');
    } finally {
      setIsSubmitting(false);
    }
  };

  const handleToggleActive = async (s: StaffProfile) => {
    if (currentStaff?.id === s.id) {
      alert('Cannot deactivate your own active superuser account.');
      return;
    }

    try {
      if (isSupabaseConfigured) {
        if (s.is_active) {
          const { error } = await deactivateStaffProfile(s.id);
          if (error) throw error;
        } else {
          const { error } = await updateStaffProfile(s.id, { is_active: true });
          if (error) throw error;
        }
        await loadStaff();
      } else {
        if (s.is_active) {
          store.deactivateStaffMember(s.id);
        } else {
          store.updateStaffMember(s.id, { is_active: true });
        }
        setStaffList(store.getStaffMembers());
      }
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
            {isSupabaseConfigured
              ? 'Authoritative PostgreSQL staff directory and Supabase Auth credentials.'
              : 'Create, configure, and manage laboratory staff accounts (local storage mode).'}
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
              {isLoadingStaff ? (
                <tr>
                  <td colSpan={6} style={{ textAlign: 'center', padding: '2.5rem', color: 'var(--text-muted)' }}>
                    <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', gap: '0.5rem' }}>
                      <Loader2 size={18} className="spin" />
                      <span>Loading staff directory from database...</span>
                    </div>
                  </td>
                </tr>
              ) : staffList.length === 0 ? (
                <tr>
                  <td colSpan={6} style={{ textAlign: 'center', padding: '2.5rem', color: 'var(--text-muted)' }}>
                    No staff accounts found. Click "Create Staff Account" to provision a new user.
                  </td>
                </tr>
              ) : (
                staffList.map((s) => (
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
                ))
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Add Staff Modal */}
      {isAddOpen && (
        <div className="modal-overlay" onClick={() => !isSubmitting && setIsAddOpen(false)}>
          <div className="modal-content" onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3 style={{ fontSize: '1.15rem', fontWeight: 700 }}>Create New Staff Account</h3>
              <button onClick={() => !isSubmitting && setIsAddOpen(false)} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>
            <StaffForm
              onSubmit={handleCreateStaff}
              submitLabel="Provision Account"
              isLoading={isSubmitting}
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
              temporaryPassword={temporaryPassword}
              setTemporaryPassword={setTemporaryPassword}
              onCancel={() => setIsAddOpen(false)}
            />
          </div>
        </div>
      )}

      {/* Edit Staff Modal */}
      {editStaff && (
        <div className="modal-overlay" onClick={() => !isSubmitting && setEditStaff(null)}>
          <div className="modal-content" onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3 style={{ fontSize: '1.15rem', fontWeight: 700 }}>
                Edit Staff — {editStaff.full_name}
              </h3>
              <button onClick={() => !isSubmitting && setEditStaff(null)} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>
            <StaffForm
              onSubmit={handleUpdateStaff}
              submitLabel="Save Changes"
              isLoading={isSubmitting}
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

      {/* Generated Credentials Modal */}
      {createdCredentialsModal && (
        <div className="modal-overlay" style={{ zIndex: 80 }}>
          <div className="modal-content" style={{ maxWidth: '460px' }}>
            <div className="modal-header">
              <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                <CheckCircle size={20} style={{ color: 'var(--emerald-accent)' }} />
                <h3 style={{ fontSize: '1.15rem', fontWeight: 700 }}>Staff Account Provisioned</h3>
              </div>
              <button
                onClick={() => setCreatedCredentialsModal(null)}
                className="btn btn-secondary btn-sm"
              >
                <X size={15} />
              </button>
            </div>
            <div className="modal-body">
              <p style={{ fontSize: '0.85rem', color: 'var(--text-secondary)', marginBottom: '1.25rem' }}>
                The account for <strong>{createdCredentialsModal.full_name}</strong> has been registered in Supabase Auth and linked to the laboratory database.
              </p>

              <div style={{ background: 'var(--bg-input)', padding: '1rem', borderRadius: 'var(--radius-md)', border: '1px solid var(--border-light)', marginBottom: '1rem' }}>
                <div style={{ fontSize: '0.75rem', color: 'var(--text-muted)', marginBottom: '0.25rem' }}>LOGIN EMAIL</div>
                <div style={{ fontWeight: 700, fontSize: '0.9rem', marginBottom: '0.75rem' }}>{createdCredentialsModal.email}</div>

                {createdCredentialsModal.temporary_password && (
                  <>
                    <div style={{ fontSize: '0.75rem', color: 'var(--text-muted)', marginBottom: '0.25rem' }}>TEMPORARY PASSWORD</div>
                    <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', background: 'rgba(255, 255, 255, 0.05)', padding: '0.5rem 0.75rem', borderRadius: 'var(--radius-sm)' }}>
                      <code style={{ fontSize: '0.95rem', color: 'var(--cyan-accent)', fontWeight: 700 }}>
                        {createdCredentialsModal.temporary_password}
                      </code>
                      <button
                        type="button"
                        onClick={() => {
                          if (createdCredentialsModal?.temporary_password) {
                            navigator.clipboard.writeText(createdCredentialsModal.temporary_password);
                            setCopied(true);
                            setTimeout(() => setCopied(false), 2000);
                          }
                        }}
                        className="btn btn-secondary btn-sm"
                        style={{ padding: '0.25rem 0.6rem', fontSize: '0.75rem' }}
                      >
                        {copied ? <Check size={13} style={{ color: 'var(--emerald-accent)' }} /> : <Copy size={13} />}
                        <span>{copied ? 'Copied' : 'Copy'}</span>
                      </button>
                    </div>
                  </>
                )}
              </div>

              <div style={{ fontSize: '0.78rem', color: 'var(--text-muted)', lineHeight: 1.4 }}>
                The staff member can sign in using these credentials or use the <strong>Forgot Password?</strong> recovery link to set their own password at any time.
              </div>
            </div>
            <div className="modal-footer">
              <button
                onClick={() => setCreatedCredentialsModal(null)}
                className="btn btn-primary"
                style={{ width: '100%' }}
              >
                Done
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
