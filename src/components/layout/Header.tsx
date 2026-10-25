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
} from 'lucide-react';
import { store } from '../../lib/store';
import type { StaffProfile, LabSettings } from '../../types';

interface HeaderProps {
  currentStaff: StaffProfile | null;
  settings: LabSettings;
  onOpenClosingModal: () => void;
  onOpenSettingsModal: () => void;
}

export const Header: React.FC<HeaderProps> = ({
  currentStaff,
  settings,
  onOpenClosingModal,
  onOpenSettingsModal,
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
    store.setCurrentStaff(id);
    setShowUserDropdown(false);
  };

  return (
    <header className="app-header no-print">
      <div className="brand-badge">
        <div className="icon-box">
          <FlaskConical size={20} />
        </div>
        <div>
          <div style={{ fontSize: '1.05rem', fontWeight: 800, letterSpacing: '-0.01em', color: 'var(--text-primary)' }}>
            {settings.lab_name}
          </div>
          <div style={{ fontSize: '0.72rem', color: 'var(--text-secondary)', fontWeight: 500 }}>
            {settings.lab_tagline || 'Medical Diagnostic Laboratory Information System'}
          </div>
        </div>
      </div>

      <div style={{ display: 'flex', alignItems: 'center', gap: '0.85rem' }}>
        {/* Daily Cash Closing Button for Normal Staff */}
        {currentStaff?.role === 'normal_user' && (
          <button
            onClick={onOpenClosingModal}
            className="btn btn-primary btn-sm pulse-glow"
            title="Submit today's physical cash closing"
          >
            <Wallet size={15} />
            <span>Submit Daily Closing</span>
          </button>
        )}

        {/* Superuser shortcut to settings */}
        {currentStaff?.role === 'superuser' && (
          <button
            onClick={onOpenSettingsModal}
            className="btn btn-secondary btn-sm"
            title="Laboratory Settings & Numbering Configuration"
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
          style={{ padding: '0.45rem' }}
        >
          {theme === 'dark' ? <Sun size={16} /> : <Moon size={16} />}
        </button>

        {/* User Account Switcher Dropdown */}
        <div style={{ position: 'relative' }}>
          <button
            onClick={() => setShowUserDropdown(!showUserDropdown)}
            className="btn btn-secondary btn-sm"
            style={{ display: 'flex', alignItems: 'center', gap: '0.5rem', padding: '0.4rem 0.75rem' }}
          >
            {currentStaff?.role === 'superuser' ? (
              <ShieldAlert size={16} style={{ color: 'var(--purple-accent)' }} />
            ) : (
              <UserCheck size={16} style={{ color: 'var(--emerald-accent)' }} />
            )}
            <div style={{ textAlign: 'left', lineHeight: 1.2 }}>
              <div style={{ fontSize: '0.8rem', fontWeight: 700 }}>{currentStaff?.full_name || 'Select Staff'}</div>
              <div style={{ fontSize: '0.68rem', color: 'var(--text-muted)' }}>
                {currentStaff?.role === 'superuser' ? 'Superuser / Director' : 'Normal Staff'}
              </div>
            </div>
            <ChevronDown size={14} style={{ color: 'var(--text-muted)' }} />
          </button>

          {showUserDropdown && (
            <div
              className="glass-panel-elevated"
              style={{
                position: 'absolute',
                right: 0,
                top: '120%',
                width: '280px',
                zIndex: 60,
                padding: '0.6rem',
              }}
            >
              <div
                style={{
                  padding: '0.35rem 0.5rem',
                  fontSize: '0.72rem',
                  fontWeight: 700,
                  color: 'var(--text-muted)',
                  textTransform: 'uppercase',
                  borderBottom: '1px solid var(--border-light)',
                  marginBottom: '0.4rem',
                }}
              >
                Switch Active Staff Session
              </div>

              {staffMembers.map((s) => (
                <div
                  key={s.id}
                  onClick={() => handleSwitchStaff(s.id)}
                  style={{
                    padding: '0.5rem',
                    borderRadius: 'var(--radius-sm)',
                    cursor: 'pointer',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'space-between',
                    background: currentStaff?.id === s.id ? 'var(--bg-elevated)' : 'transparent',
                    marginBottom: '0.2rem',
                  }}
                  onMouseEnter={(e) => {
                    e.currentTarget.style.background = 'var(--bg-card-hover)';
                  }}
                  onMouseLeave={(e) => {
                    e.currentTarget.style.background =
                      currentStaff?.id === s.id ? 'var(--bg-elevated)' : 'transparent';
                  }}
                >
                  <div>
                    <div style={{ fontSize: '0.82rem', fontWeight: 600 }}>{s.full_name}</div>
                    <div style={{ fontSize: '0.7rem', color: 'var(--text-secondary)' }}>{s.email}</div>
                  </div>
                  <span
                    className={`role-badge ${s.role === 'superuser' ? 'superuser' : 'normal'}`}
                    style={{ fontSize: '0.65rem' }}
                  >
                    {s.role === 'superuser' ? 'Admin' : 'Staff'}
                  </span>
                </div>
              ))}
            </div>
          )}
        </div>
      </div>
    </header>
  );
};
