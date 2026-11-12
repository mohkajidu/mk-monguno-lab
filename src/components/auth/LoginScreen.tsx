import React, { useState } from 'react';
import {
  FlaskConical,
  Lock,
  Mail,
  AlertTriangle,
  ShieldCheck,
  ArrowRight,
  Loader2,
  CheckCircle,
  KeyRound,
  X,
  Eye,
  EyeOff,
} from 'lucide-react';
import {
  signIn,
  getStaffProfileForCurrentUser,
  signOut,
  resetPasswordForEmail,
  normalizeEmail,
} from '../../lib/dataAccess';
import { store } from '../../lib/store';
import { isSupabaseConfigured } from '../../lib/supabase';
import type { StaffProfile } from '../../types';

interface LoginScreenProps {
  onLoginSuccess: (staff: StaffProfile) => void;
}

export const LoginScreen: React.FC<LoginScreenProps> = ({ onLoginSuccess }) => {
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [isLoading, setIsLoading] = useState(false);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);

  // Password Recovery State
  const [showRecoveryModal, setShowRecoveryModal] = useState(false);
  const [recoveryEmail, setRecoveryEmail] = useState('');
  const [isRecovering, setIsRecovering] = useState(false);
  const [recoveryMessage, setRecoveryMessage] = useState<string | null>(null);
  const [recoveryError, setRecoveryError] = useState<string | null>(null);

  const handleRecoverySubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setRecoveryError(null);
    setRecoveryMessage(null);

    const normalizedRecoveryEmail = normalizeEmail(recoveryEmail);
    if (!normalizedRecoveryEmail) {
      setRecoveryError('Please enter your laboratory email address.');
      return;
    }

    setIsRecovering(true);

    try {
      if (!isSupabaseConfigured) {
        setRecoveryMessage(
          'In local development mode without Supabase, password recovery is simulated. In production, instructions are dispatched via email.'
        );
        return;
      }

      const { error } = await resetPasswordForEmail(normalizedRecoveryEmail);
      if (error) {
        if (error.message.toLowerCase().includes('rate') || error.message.toLowerCase().includes('limit')) {
          throw new Error('Too many recovery requests. Please wait a minute before requesting another link.');
        }
        throw new Error(error.message);
      }

      // Neutral confirmation message that does not disclose account existence
      setRecoveryMessage(
        'If an active laboratory staff profile exists for this email address, password recovery instructions have been sent. Please check your inbox and spam folder.'
      );
    } catch (err: any) {
      setRecoveryError(err.message || 'Failed to request password recovery. Please check your connection.');
    } finally {
      setIsRecovering(false);
    }
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setErrorMessage(null);

    const normalizedEmail = normalizeEmail(email);
    if (!normalizedEmail || !password) {
      setErrorMessage('Please enter both your laboratory email and password.');
      return;
    }

    setIsLoading(true);

    try {
      if (!isSupabaseConfigured) {
        // Offline / Unconfigured fallback for development
        const staffMembers = store.getStaffMembers();
        const found = staffMembers.find((s) => normalizeEmail(s.email) === normalizedEmail);
        if (!found || !found.is_active) {
          throw new Error('No active local staff profile matches this email.');
        }
        store.setAuthenticatedStaff(found);
        onLoginSuccess(found);
        return;
      }

      // Authoritative Supabase Auth (email normalized; password preserved verbatim)
      const { data: authenticatedUser, error: authError } = await signIn(normalizedEmail, password);
      if (authError || !authenticatedUser) {
        throw authError || new Error('Sign‑in failed: Authentication did not return an active user session.');
      }

      // Fetch active staff profile mapped to auth.uid()
      const { data: profile, error: profileError } = await getStaffProfileForCurrentUser(authenticatedUser);
      if (profileError || !profile) {
        try {
          await signOut({ localOnly: true });
        } catch {
          // Ignore secondary cleanup error so primary profile/RLS message surfaces cleanly
        }
        throw (
          profileError ||
          new Error(
            'Access Denied (Profile/RLS): Your account is authenticated, but no active laboratory staff profile is mapped to your identity.'
          )
        );
      }

      if (!profile.is_active) {
        try {
          await signOut({ localOnly: true });
        } catch {
          // Ignore secondary cleanup error
        }
        throw new Error('Access Denied: Your laboratory staff profile is currently deactivated.');
      }

      store.setAuthenticatedStaff(profile);
      onLoginSuccess(profile);
    } catch (err: any) {
      setErrorMessage(err.message || 'Authentication failed. Please verify credentials.');
    } finally {
      setIsLoading(false);
    }
  };

  return (
    <div
      style={{
        minHeight: '100vh',
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        background: 'var(--bg-primary)',
        backgroundImage:
          'radial-gradient(ellipse at 20% 20%, rgba(16, 185, 129, 0.08) 0%, transparent 60%), radial-gradient(ellipse at 80% 80%, rgba(6, 182, 212, 0.08) 0%, transparent 60%)',
        padding: '1rem',
      }}
    >
      <div
        className="glass-panel-elevated"
        style={{
          width: '100%',
          maxWidth: '440px',
          padding: '2rem 1.25rem',
          borderRadius: 'var(--radius-lg)',
          boxShadow: '0 20px 40px rgba(0, 0, 0, 0.35)',
        }}
      >
        {/* Lab Branding Header */}
        <div style={{ textAlign: 'center', marginBottom: '2rem' }}>
          <div
            style={{
              width: '56px',
              height: '56px',
              borderRadius: '50%',
              background: 'linear-gradient(135deg, rgba(16, 185, 129, 0.2), rgba(6, 182, 212, 0.2))',
              border: '1px solid rgba(16, 185, 129, 0.4)',
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
              color: 'var(--emerald-accent)',
              marginBottom: '1rem',
            }}
          >
            <FlaskConical size={28} />
          </div>

          <h1
            style={{
              fontSize: '1.25rem',
              fontWeight: 800,
              letterSpacing: '-0.02em',
              color: 'var(--text-primary)',
              margin: '0 0 0.35rem 0',
            }}
          >
            MK MONGUNO DIAGNOSTIC LABORATORY
          </h1>
          <p
            style={{
              fontSize: '0.78rem',
              color: 'var(--text-secondary)',
              margin: 0,
              fontWeight: 500,
            }}
          >
            Laboratory Information System &mdash; Authoritative Access
          </p>
        </div>

        {/* Security / Notice Badge */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: '0.5rem',
            padding: '0.65rem 0.85rem',
            background: 'rgba(16, 185, 129, 0.08)',
            border: '1px solid rgba(16, 185, 129, 0.25)',
            borderRadius: 'var(--radius-sm)',
            fontSize: '0.75rem',
            color: 'var(--emerald-accent)',
            marginBottom: '1.5rem',
          }}
        >
          <ShieldCheck size={16} style={{ flexShrink: 0 }} />
          <span>
            {isSupabaseConfigured
              ? 'Connected to production database (Supabase Auth)'
              : 'Standalone mode — local development environment'}
          </span>
        </div>

        {/* Error Alert */}
        {errorMessage && (
          <div
            style={{
              display: 'flex',
              alignItems: 'flex-start',
              gap: '0.65rem',
              padding: '0.85rem',
              background: 'rgba(239, 68, 68, 0.1)',
              border: '1px solid rgba(239, 68, 68, 0.3)',
              borderRadius: 'var(--radius-sm)',
              fontSize: '0.8rem',
              color: 'var(--crimson-accent)',
              marginBottom: '1.5rem',
              lineHeight: 1.4,
            }}
          >
            <AlertTriangle size={18} style={{ flexShrink: 0, marginTop: '2px' }} />
            <div>{errorMessage}</div>
          </div>
        )}

        {/* Login Form */}
        <form onSubmit={handleSubmit}>
          <div style={{ marginBottom: '1.2rem' }}>
            <label
              htmlFor="auth-email-input"
              style={{
                display: 'block',
                fontSize: '0.78rem',
                fontWeight: 600,
                color: 'var(--text-secondary)',
                marginBottom: '0.4rem',
              }}
            >
              Staff Email Address
            </label>
            <div style={{ position: 'relative' }}>
              <Mail
                size={16}
                style={{
                  position: 'absolute',
                  left: '0.85rem',
                  top: '50%',
                  transform: 'translateY(-50%)',
                  color: 'var(--text-muted)',
                }}
              />
              <input
                id="auth-email-input"
                type="email"
                inputMode="email"
                autoComplete="email"
                autoCapitalize="none"
                autoCorrect="off"
                spellCheck={false}
                value={email}
                onChange={(e) => setEmail(e.target.value)}
                placeholder="staff@mkmongunolab.org"
                required
                style={{
                  width: '100%',
                  padding: '0.65rem 0.85rem 0.65rem 2.5rem',
                  fontSize: '0.88rem',
                  borderRadius: 'var(--radius-sm)',
                  border: '1px solid var(--border-medium)',
                  background: 'var(--bg-input)',
                  color: 'var(--text-primary)',
                  boxSizing: 'border-box',
                }}
              />
            </div>
          </div>

          <div style={{ marginBottom: '1.75rem' }}>
            <label
              htmlFor="auth-password-input"
              style={{
                display: 'block',
                fontSize: '0.78rem',
                fontWeight: 600,
                color: 'var(--text-secondary)',
                marginBottom: '0.4rem',
              }}
            >
              Password
            </label>
            <div style={{ position: 'relative' }}>
              <Lock
                size={16}
                style={{
                  position: 'absolute',
                  left: '0.85rem',
                  top: '50%',
                  transform: 'translateY(-50%)',
                  color: 'var(--text-muted)',
                }}
              />
              <input
                id="auth-password-input"
                type={showPassword ? 'text' : 'password'}
                autoComplete="current-password"
                autoCapitalize="none"
                autoCorrect="off"
                spellCheck={false}
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                placeholder="••••••••••••"
                required
                style={{
                  width: '100%',
                  padding: '0.65rem 2.5rem 0.65rem 2.5rem',
                  fontSize: '0.88rem',
                  borderRadius: 'var(--radius-sm)',
                  border: '1px solid var(--border-medium)',
                  background: 'var(--bg-input)',
                  color: 'var(--text-primary)',
                  boxSizing: 'border-box',
                }}
              />
              <button
                type="button"
                id="toggle-login-password-visibility"
                onClick={() => setShowPassword(!showPassword)}
                aria-label={showPassword ? 'Hide password' : 'Show password'}
                style={{
                  position: 'absolute',
                  right: '0.85rem',
                  top: '50%',
                  transform: 'translateY(-50%)',
                  background: 'none',
                  border: 'none',
                  color: 'var(--text-muted)',
                  cursor: 'pointer',
                  padding: '0.2rem',
                  display: 'flex',
                  alignItems: 'center',
                }}
              >
                {showPassword ? <EyeOff size={16} /> : <Eye size={16} />}
              </button>
            </div>
            <div style={{ display: 'flex', justifyContent: 'flex-end', marginTop: '0.45rem' }}>
              <button
                type="button"
                onClick={() => {
                  setRecoveryEmail(normalizeEmail(email));
                  setRecoveryMessage(null);
                  setRecoveryError(null);
                  setShowRecoveryModal(true);
                }}
                id="auth-forgot-password-link"
                style={{
                  background: 'none',
                  border: 'none',
                  padding: 0,
                  color: 'var(--cyan-accent)',
                  fontSize: '0.78rem',
                  fontWeight: 600,
                  cursor: 'pointer',
                  textDecoration: 'underline',
                }}
              >
                Forgot Password?
              </button>
            </div>
          </div>

          <button
            id="auth-submit-btn"
            type="submit"
            disabled={isLoading}
            className="btn btn-primary"
            style={{
              width: '100%',
              padding: '0.75rem',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              gap: '0.5rem',
              fontSize: '0.9rem',
              fontWeight: 700,
              cursor: isLoading ? 'not-allowed' : 'pointer',
              opacity: isLoading ? 0.75 : 1,
            }}
          >
            {isLoading ? (
              <>
                <Loader2 size={18} className="spin" />
                <span>Authenticating with Laboratory Database...</span>
              </>
            ) : (
              <>
                <span>Sign In to Laboratory System</span>
                <ArrowRight size={16} />
              </>
            )}
          </button>
        </form>

        {/* Password Recovery Modal */}
        {showRecoveryModal && (
          <div className="modal-overlay" style={{ zIndex: 70 }}>
            <div className="modal-content" style={{ maxWidth: '420px' }}>
              <div className="modal-header">
                <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                  <KeyRound size={18} style={{ color: 'var(--cyan-accent)' }} />
                  <h3 style={{ fontSize: '1.05rem', fontWeight: 700 }}>Password Recovery</h3>
                </div>
                <button
                  type="button"
                  onClick={() => setShowRecoveryModal(false)}
                  className="btn btn-secondary btn-sm"
                  style={{ padding: '0.35rem' }}
                >
                  <X size={15} />
                </button>
              </div>

              {recoveryMessage ? (
                <div className="modal-body" style={{ textAlign: 'center', padding: '1.5rem 1rem' }}>
                  <CheckCircle
                    size={42}
                    style={{ color: 'var(--emerald-accent)', margin: '0 auto 0.85rem' }}
                  />
                  <h4 style={{ fontSize: '1rem', fontWeight: 700, marginBottom: '0.4rem' }}>
                    Recovery Instructions Dispatched
                  </h4>
                  <p style={{ fontSize: '0.82rem', color: 'var(--text-secondary)', lineHeight: 1.5 }}>
                    {recoveryMessage}
                  </p>
                  <div style={{ marginTop: '1.5rem' }}>
                    <button
                      type="button"
                      onClick={() => setShowRecoveryModal(false)}
                      className="btn btn-primary"
                      style={{ width: '100%' }}
                    >
                      Return to Sign In
                    </button>
                  </div>
                </div>
              ) : (
                <form onSubmit={handleRecoverySubmit}>
                  <div className="modal-body">
                    {recoveryError && (
                      <div
                        style={{
                          display: 'flex',
                          alignItems: 'flex-start',
                          gap: '0.6rem',
                          padding: '0.75rem',
                          background: 'rgba(239, 68, 68, 0.1)',
                          border: '1px solid rgba(239, 68, 68, 0.3)',
                          borderRadius: 'var(--radius-sm)',
                          fontSize: '0.8rem',
                          color: 'var(--crimson-accent)',
                          marginBottom: '1rem',
                          lineHeight: 1.4,
                        }}
                      >
                        <AlertTriangle size={16} style={{ flexShrink: 0, marginTop: '2px' }} />
                        <div>{recoveryError}</div>
                      </div>
                    )}

                    <p style={{ fontSize: '0.82rem', color: 'var(--text-secondary)', marginBottom: '1rem', lineHeight: 1.4 }}>
                      Enter your laboratory staff email address below. We will send you instructions to reset your password.
                    </p>

                    <div className="form-group">
                      <label className="form-label" htmlFor="recovery-email-input">
                        Staff Email Address
                      </label>
                      <div style={{ position: 'relative' }}>
                        <Mail
                          size={16}
                          style={{
                            position: 'absolute',
                            left: '0.85rem',
                            top: '50%',
                            transform: 'translateY(-50%)',
                            color: 'var(--text-muted)',
                          }}
                        />
                        <input
                          id="recovery-email-input"
                          type="email"
                          inputMode="email"
                          autoComplete="email"
                          autoCapitalize="none"
                          autoCorrect="off"
                          spellCheck={false}
                          required
                          value={recoveryEmail}
                          onChange={(e) => setRecoveryEmail(e.target.value)}
                          placeholder="staff@mkmongunolab.org"
                          className="form-input"
                          style={{ paddingLeft: '2.5rem' }}
                        />
                      </div>
                    </div>
                  </div>

                  <div className="modal-footer">
                    <button
                      type="button"
                      onClick={() => setShowRecoveryModal(false)}
                      disabled={isRecovering}
                      className="btn btn-secondary"
                    >
                      Cancel
                    </button>
                    <button
                      type="submit"
                      disabled={isRecovering}
                      className="btn btn-primary"
                      id="recovery-submit-btn"
                    >
                      {isRecovering ? (
                        <>
                          <Loader2 size={16} className="spin" />
                          <span>Sending Link...</span>
                        </>
                      ) : (
                        <span>Send Recovery Link</span>
                      )}
                    </button>
                  </div>
                </form>
              )}
            </div>
          </div>
        )}

        <div
          style={{
            marginTop: '2rem',
            paddingTop: '1.25rem',
            borderTop: '1px solid var(--border-light)',
            textAlign: 'center',
            fontSize: '0.72rem',
            color: 'var(--text-muted)',
            lineHeight: 1.5,
          }}
        >
          Access is restricted to authorized laboratory personnel of MK Monguno Diagnostic Laboratory.
          All actions, visits, payments, and result entries are audited and logged with cryptographic integrity.
        </div>
      </div>
    </div>
  );
};
