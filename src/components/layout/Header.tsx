import React, { useState } from 'react';
import {
  FlaskConical,
  UserCheck,
  ShieldAlert,
  Moon,
  Sun,
  Wallet,
  Settings,
  ChevronDown,
  LogOut,
  ShieldCheck,
  Menu,
} from 'lucide-react';
import { store } from '../../lib/store';
import { isSupabaseConfigured } from '../../lib/supabase';
import type { StaffProfile, LabSettings } from '../../types';

interface HeaderProps {
  currentStaff: StaffProfile | null;
  settings: LabSettings;
  onOpenClosingModal: () => void;
  onOpenSettingsModal: () => void;
  onSignOut: () => void;
  onOpenMobileMenu?: () => void;
}

export const Header: React.FC<HeaderProps> = ({
  currentStaff,
  settings,
  onOpenClosingModal,
  onOpenSettingsModal,
  onSignOut,
  onOpenMobileMenu,
}) => {
  const [theme, setTheme] = useState<'dark' | 'light'>('dark');
  const [showUserDropdown, setShowUserDropdown] = useState(false);
  const staffMembers = store.getStaffMembers();

  const toggleTheme = () => {
    const next = theme === 'dark' ? 'light' : 'dark';
    setTheme(next);
    document.documentElement.setAttribute('data-theme', next);
  };

  const handleSwitchStaff = (id: string) => {
    if (isSupabaseConfigured) return;
    store.setCurrentStaff(id);
    setShowUserDropdown(false);
  };

  return (
    <header className="app-header no-print">
      <div style={{ display: 'flex', alignItems: 'center', gap: '0.65rem' }}>
        {onOpenMobileMenu && (
          <button
            onClick={onOpenMobileMenu}
            className="btn btn-secondary btn-sm mobile-only"
            title="Open navigation menu"
            style={{ padding: '0.45rem', minWidth: '40px', minHeight: '40px' }}
            id="mobile-nav-toggle-btn"
          >
            <Menu size={18} />
          </button>
        )}

        <div className="brand-badge">
          <div className="icon-box" style={{ flexShrink: 0 }}>
            <FlaskConical size={18} />
          </div>
          <div>
            <div className="brand-name" style={{ fontSize: '1.05rem', fontWeight: 800, letterSpacing: '-0.01em', color: 'var(--text-primary)', lineHeight: 1.2 }}>
              {settings.lab_name}
            </div>
            <div className="brand-tagline" style={{ fontSize: '0.72rem', color: 'var(--text-secondary)', fontWeight: 500 }}>
              {settings.lab_tagline || 'Medical Diagnostic Laboratory Information System'}
            </div>
          </div>
        </div>
      </div>

      <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
        {/* Daily Cash Closing Button for Normal Staff */}
        {currentStaff?.role === 'normal_user' && (
          <button
            onClick={onOpenClosingModal}
            className="btn btn-primary btn-sm pulse-glow"
            title="Submit today's physical cash closing"
          >
            <Wallet size={15} />
            <span className="desktop-only">Submit Daily Closing</span>
            <span className="mobile-only">Closing</span>
          </button>
        )}

        {/* Superuser shortcut to settings */}
        {currentStaff?.role === 'superuser' && (
          <button
            onClick={onOpenSettingsModal}
            className="btn btn-secondary btn-sm"
            title="Laboratory Settings & Numbering Configuration"
            style={{ padding: '0.45rem', minWidth: '38px', minHeight: '38px' }}
          >
            <Settings size={15} />
            <span style={{ display: 'none' }}>Settings</span>
          </button>
        )}

        {/* Theme Toggle */}
        <button
          onClick={toggleTheme}
          className="btn btn-secondary btn-sm"
          title="Toggle Dark / Light Mode"
          style={{ padding: '0.45rem', minWidth: '38px', minHeight: '38px' }}
        >
          {theme === 'dark' ? <Sun size={15} /> : <Moon size={15} />}
        </button>

        {/* User Account / Profile Dropdown */}
        <div style={{ position: 'relative' }}>
          <button
            onClick={() => setShowUserDropdown(!showUserDropdown)}
            className="btn btn-secondary btn-sm"
            style={{ display: 'flex', alignItems: 'center', gap: '0.4rem', padding: '0.4rem 0.65rem', minHeight: '38px' }}
            id="user-profile-menu-btn"
          >
            {currentStaff?.role === 'superuser' ? (
              <ShieldAlert size={16} style={{ color: 'var(--purple-accent)', flexShrink: 0 }} />
            ) : (
              <UserCheck size={16} style={{ color: 'var(--emerald-accent)', flexShrink: 0 }} />
            )}
            <div className="desktop-only" style={{ textAlign: 'left', lineHeight: 1.2 }}>
              <div style={{ fontSize: '0.8rem', fontWeight: 700 }}>{currentStaff?.full_name || 'Select Staff'}</div>
              <div style={{ fontSize: '0.68rem', color: 'var(--text-muted)' }}>
                {currentStaff?.role === 'superuser' ? 'Superuser' : 'Normal Staff'}
              </div>
            </div>
            <ChevronDown size={14} style={{ color: 'var(--text-muted)', flexShrink: 0 }} />
          </button>

          {showUserDropdown && (
            <div
              className="glass-panel-elevated"
              style={{
                position: 'absolute',
                right: 0,
                top: '120%',
                width: 'min(300px, calc(100vw - 1.5rem))',
                zIndex: 60,
                padding: '0.85rem',
                borderRadius: 'var(--radius-md)',
              }}
            >
              <div
                style={{
                  paddingBottom: '0.6rem',
                  borderBottom: '1px solid var(--border-light)',
                  marginBottom: '0.6rem',
                }}
              >
                <div style={{ fontSize: '0.88rem', fontWeight: 700, color: 'var(--text-primary)' }}>
                  {currentStaff?.full_name}
                </div>
                <div style={{ fontSize: '0.75rem', color: 'var(--text-secondary)', marginTop: '2px' }}>
                  {currentStaff?.email}
                </div>
                <div style={{ display: 'flex', alignItems: 'center', gap: '0.4rem', marginTop: '0.5rem' }}>
                  <span
                    className={`role-badge ${currentStaff?.role === 'superuser' ? 'superuser' : 'normal'}`}
                    style={{ fontSize: '0.7rem' }}
                  >
                    {currentStaff?.role === 'superuser' ? 'Superuser (Director)' : 'Standard Laboratory Staff'}
                  </span>
                  {isSupabaseConfigured && (
                    <span
                      style={{
                        display: 'inline-flex',
                        alignItems: 'center',
                        gap: '3px',
                        fontSize: '0.65rem',
                        color: 'var(--emerald-accent)',
                      }}
                    >
                      <ShieldCheck size={12} /> DB-Verified
                    </span>
                  )}
                </div>
              </div>

              {/* Offline Demo Switcher (Only when Supabase is NOT configured) */}
              {!isSupabaseConfigured && (
                <div style={{ marginBottom: '0.6rem' }}>
                  <div
                    style={{
                      fontSize: '0.68rem',
                      fontWeight: 700,
                      color: 'var(--text-muted)',
                      textTransform: 'uppercase',
                      marginBottom: '0.3rem',
                    }}
                  >
                    Development Session Switcher
                  </div>
                  {staffMembers.map((s) => (
                    <div
                      key={s.id}
                      onClick={() => handleSwitchStaff(s.id)}
                      style={{
                        padding: '0.4rem 0.5rem',
                        borderRadius: 'var(--radius-sm)',
                        cursor: 'pointer',
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'space-between',
                        background: currentStaff?.id === s.id ? 'var(--bg-elevated)' : 'transparent',
                        marginBottom: '0.2rem',
                        fontSize: '0.78rem',
                      }}
                    >
                      <span>{s.full_name}</span>
                      <span className={`role-badge ${s.role === 'superuser' ? 'superuser' : 'normal'}`} style={{ fontSize: '0.62rem' }}>
                        {s.role === 'superuser' ? 'Admin' : 'Staff'}
                      </span>
                    </div>
                  ))}
                </div>
              )}

              {/* Sign Out Button */}
              <button
                id="staff-sign-out-btn"
                onClick={() => {
                  setShowUserDropdown(false);
                  onSignOut();
                }}
                className="btn btn-secondary btn-sm"
                style={{
                  width: '100%',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  gap: '0.5rem',
                  color: 'var(--crimson-accent)',
                  borderColor: 'rgba(239, 68, 68, 0.3)',
                  marginTop: '0.4rem',
                }}
              >
                <LogOut size={14} />
                <span>Sign Out</span>
              </button>
            </div>
          )}
        </div>
      </div>
    </header>
  );
};
