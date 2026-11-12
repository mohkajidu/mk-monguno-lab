import { useState, useEffect, useCallback, useRef } from 'react';
import { Loader2 } from 'lucide-react';
import './styles/index.css';

import { store } from './lib/store';
import { signOut, getStaffProfileForCurrentUser } from './lib/dataAccess';
import { supabase, isSupabaseConfigured, clearCorruptedLocalAuthStorage } from './lib/supabase';
import type { StaffProfile, LabSettings, PatientVisit, Patient } from './types';

// Layout & Auth
import { Header } from './components/layout/Header';
import { LoginScreen } from './components/auth/LoginScreen';
import { PasswordUpdateModal } from './components/auth/PasswordUpdateModal';

// Modals
import { NormalStaffClosingModal } from './components/closing/NormalStaffClosingModal';
import { LabSettingsModal } from './components/settings/LabSettingsModal';

// Pages / Views
import { SuperuserDashboard } from './components/dashboard/SuperuserDashboard';
import { PatientManagement } from './components/patients/PatientManagement';
import { TestCatalogueManager } from './components/catalogue/TestCatalogueManager';
import { VisitOrderManager } from './components/visits/VisitOrderManager';
import { PaymentManager } from './components/payments/PaymentManager';
import { ResultsManager } from './components/results/ResultsManager';
import { SuperuserClosingReconciliation } from './components/closing/SuperuserClosingReconciliation';
import { StaffManager } from './components/staff/StaffManager';
import { AuditLogViewer } from './components/audit/AuditLogViewer';
import { WordDocImporter } from './components/import/WordDocImporter';

// --- Navigation Definition ---
type TabId =
  | 'dashboard'
  | 'patients'
  | 'visits'
  | 'payments'
  | 'catalogue'
  | 'results'
  | 'closing'
  | 'staff'
  | 'import'
  | 'audit';

interface NavTab {
  id: TabId;
  label: string;
  icon: string;
  superuserOnly?: boolean;
  hideFromSuperuser?: boolean;
}

const ALL_TABS: NavTab[] = [
  { id: 'dashboard', label: 'Dashboard', icon: '📊', superuserOnly: true },
  { id: 'patients', label: 'Patients', icon: '🧑‍⚕️' },
  { id: 'visits', label: 'Visits & Orders', icon: '🔬' },
  { id: 'payments', label: 'Payments', icon: '💰' },
  { id: 'catalogue', label: 'Test Catalogue', icon: '📋' },
  { id: 'results', label: 'Results & Reports', icon: '📄' },
  { id: 'closing', label: 'Daily Closing', icon: '🏦', superuserOnly: true },
  { id: 'staff', label: 'Staff Accounts', icon: '👥', superuserOnly: true },
  { id: 'import', label: 'Word Import', icon: '📁', superuserOnly: true },
  { id: 'audit', label: 'Audit Log', icon: '🔐', superuserOnly: true },
];

// --- App Root ---
function App() {
  const [isAuthChecking, setIsAuthChecking] = useState<boolean>(isSupabaseConfigured);
  const [isPasswordRecoveryActive, setIsPasswordRecoveryActive] = useState<boolean>(false);
  const [currentStaff, setCurrentStaff] = useState<StaffProfile | null>(
    isSupabaseConfigured ? null : store.getCurrentStaff()
  );
  const [settings, setSettings] = useState<LabSettings>(store.getSettings());
  const [activeTab, setActiveTab] = useState<TabId>('patients');
  const [isClosingModalOpen, setIsClosingModalOpen] = useState(false);
  const [isSettingsModalOpen, setIsSettingsModalOpen] = useState(false);
  const [isMobileDrawerOpen, setIsMobileDrawerOpen] = useState(false);

  // Cross-component linking state
  const [visitForPayment, setVisitForPayment] = useState<PatientVisit | null>(null);
  const [newVisitPatient, setNewVisitPatient] = useState<Patient | null>(null);
  const [resultOrderId, setResultOrderId] = useState<string | null>(null);

  // Subscribe to store changes (reactivity)
  useEffect(() => {
    const unsub = store.subscribe(() => {
      setCurrentStaff(store.getCurrentStaff());
      setSettings(store.getSettings());
    });
    return unsub;
  }, []);

  const currentStaffRef = useRef<StaffProfile | null>(currentStaff);
  const isPasswordRecoveryRef = useRef<boolean>(isPasswordRecoveryActive);

  useEffect(() => {
    currentStaffRef.current = currentStaff;
  }, [currentStaff]);

  useEffect(() => {
    isPasswordRecoveryRef.current = isPasswordRecoveryActive;
  }, [isPasswordRecoveryActive]);

  const applyAuthenticatedStaff = useCallback((profile: StaffProfile) => {
    const existing = store.getCurrentStaff();
    const isSameProfile =
      existing &&
      existing.id === profile.id &&
      existing.auth_user_id === profile.auth_user_id &&
      existing.role === profile.role &&
      existing.is_active === profile.is_active &&
      existing.can_enter_results === profile.can_enter_results &&
      existing.can_review_results === profile.can_review_results &&
      existing.can_add_lab_tests === profile.can_add_lab_tests;

    if (!isSameProfile) {
      store.setAuthenticatedStaff(profile);
    }
    currentStaffRef.current = profile;
    setCurrentStaff(profile);
  }, []);

  // Supabase Auth session synchronization & authoritative profile verification
  useEffect(() => {
    if (!isSupabaseConfigured || !supabase) {
      setIsAuthChecking(false);
      return;
    }

    let isMounted = true;
    // Monotonic sequence prevents slower initial getSession or overlapping auth events from overwriting newer state.
    let syncSeq = 0;

    // Self-heal any corrupted auth-token JSON before reading local session state
    clearCorruptedLocalAuthStorage();

    const clearLocalSessionSafely = async () => {
      clearCorruptedLocalAuthStorage();
      try {
        await signOut({ localOnly: true });
      } catch {
        // Ignore secondary cleanup errors on expired/corrupt local tokens
      }
      if (isMounted) {
        store.setAuthenticatedStaff(null);
        currentStaffRef.current = null;
        setCurrentStaff(null);
      }
    };

    // 1. Initial session check: Wait for getSession to resolve before showing UI
    const startupSeq = ++syncSeq;
    supabase.auth
      .getSession()
      .then(async ({ data: { session }, error: sessionError }) => {
        if (!isMounted || startupSeq !== syncSeq) return;

        if (sessionError) {
          await clearLocalSessionSafely();
          if (isMounted && startupSeq === syncSeq) {
            setIsAuthChecking(false);
          }
          return;
        }

        if (!session) {
          store.setAuthenticatedStaff(null);
          currentStaffRef.current = null;
          setCurrentStaff(null);
          setIsAuthChecking(false);
          return;
        }

        try {
          const { data: profile, error: profileError, failureReason } =
            await getStaffProfileForCurrentUser(session.user);
          if (!isMounted || startupSeq !== syncSeq) return;

          if (profile && profile.is_active && !profileError) {
            applyAuthenticatedStaff(profile);
          } else if (failureReason === 'database_or_network') {
            // Transient network error on cold start: fail closed to LoginScreen without destroying refresh tokens
            store.setAuthenticatedStaff(null);
            currentStaffRef.current = null;
            setCurrentStaff(null);
          } else {
            // Definitive auth/profile/RLS rejection: clear stale local session cleanly
            await clearLocalSessionSafely();
          }
        } catch {
          if (isMounted && startupSeq === syncSeq) {
            store.setAuthenticatedStaff(null);
            currentStaffRef.current = null;
            setCurrentStaff(null);
          }
        } finally {
          if (isMounted && startupSeq === syncSeq) {
            setIsAuthChecking(false);
          }
        }
      })
      .catch(async () => {
        if (!isMounted || startupSeq !== syncSeq) return;
        await clearLocalSessionSafely();
        if (isMounted && startupSeq === syncSeq) {
          setIsAuthChecking(false);
        }
      });

    // 2. Subscribe to Supabase Auth state changes
    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange(async (event, session) => {
      if (!isMounted) return;
      const eventSeq = ++syncSeq;

      if (event === 'PASSWORD_RECOVERY') {
        isPasswordRecoveryRef.current = true;
        setIsPasswordRecoveryActive(true);
        setIsAuthChecking(false);
        return;
      }

      if (event === 'SIGNED_OUT' || !session) {
        isPasswordRecoveryRef.current = false;
        store.setAuthenticatedStaff(null);
        currentStaffRef.current = null;
        setCurrentStaff(null);
        setIsPasswordRecoveryActive(false);
        setIsAuthChecking(false);
        return;
      }

      if (isPasswordRecoveryRef.current && event !== 'USER_UPDATED') {
        setIsAuthChecking(false);
        return;
      }

      if (
        event === 'INITIAL_SESSION' ||
        event === 'SIGNED_IN' ||
        event === 'TOKEN_REFRESHED' ||
        event === 'USER_UPDATED'
      ) {
        const { data: profile, error: profileError, failureReason } =
          await getStaffProfileForCurrentUser(session.user);
        if (!isMounted || eventSeq !== syncSeq) return;

        if (profile && profile.is_active && !profileError) {
          applyAuthenticatedStaff(profile);
        } else if (
          failureReason === 'database_or_network' &&
          currentStaffRef.current?.auth_user_id === session.user.id
        ) {
          // Preserve active session if background TOKEN_REFRESHED hits a transient mobile network blip
        } else {
          if (event !== 'SIGNED_IN') {
            clearCorruptedLocalAuthStorage();
          }
          store.setAuthenticatedStaff(null);
          currentStaffRef.current = null;
          setCurrentStaff(null);
        }
        setIsAuthChecking(false);
      }
    });

    return () => {
      isMounted = false;
      subscription.unsubscribe();
    };
  }, [applyAuthenticatedStaff]);

  const handleSignOut = async () => {
    if (isSupabaseConfigured) {
      try {
        await signOut();
      } catch {
        clearCorruptedLocalAuthStorage();
      }
    }
    store.setAuthenticatedStaff(null);
    currentStaffRef.current = null;
    setCurrentStaff(null);
  };

  const isSuperuser = currentStaff?.role === 'superuser';

  // Auto-redirect superuser to dashboard once upon initial login/profile resolution
  const initialRedirectStaffIdRef = useRef<string | null>(null);

  useEffect(() => {
    if (currentStaff) {
      if (initialRedirectStaffIdRef.current !== currentStaff.id) {
        initialRedirectStaffIdRef.current = currentStaff.id;
        if (currentStaff.role === 'superuser') {
          setActiveTab('dashboard');
        } else {
          setActiveTab('patients');
        }
      }
    } else {
      initialRedirectStaffIdRef.current = null;
    }
  }, [currentStaff]);

  // If a normal user somehow ends up on a superuser-only tab, revert them to patients
  useEffect(() => {
    if (currentStaff && currentStaff.role !== 'superuser') {
      const activeTabDef = ALL_TABS.find((t) => t.id === activeTab);
      if (activeTabDef?.superuserOnly) {
        setActiveTab('patients');
      }
    }
  }, [currentStaff, activeTab]);

  // Compute visible navigation tabs
  const visibleTabs = ALL_TABS.filter((tab) => {
    if (tab.superuserOnly && !isSuperuser) return false;
    return true;
  });

  // Cross-panel navigation helpers
  const [selectedPatientIdForDetails, setSelectedPatientIdForDetails] = useState<string | null>(null);

  const handleOpenPatientDetails = useCallback((patientId: string) => {
    setSelectedPatientIdForDetails(patientId);
    setActiveTab('patients');
  }, []);

  const handleOpenPaymentForVisit = useCallback((visit: PatientVisit) => {
    setVisitForPayment(visit);
    setActiveTab('payments');
  }, []);

  const handleInitiateNewVisit = useCallback((patient: Patient) => {
    setNewVisitPatient(patient);
    setActiveTab('visits');
  }, []);

  const handleOpenResultEntry = useCallback((orderedTestId: string) => {
    setResultOrderId(orderedTestId);
    setActiveTab('results');
  }, []);

  // Render active tab content
  const renderContent = () => {
    switch (activeTab) {
      case 'dashboard':
        return isSuperuser ? <SuperuserDashboard onOpenPatientDetails={handleOpenPatientDetails} /> : null;

      case 'patients':
        return (
          <PatientManagement
            initialSelectedPatientId={selectedPatientIdForDetails}
            onClearInitialSelectedPatient={() => setSelectedPatientIdForDetails(null)}
            onSelectVisitForDetails={(visitId) => {
              const v = store.getVisitById(visitId);
              if (v) handleOpenPaymentForVisit(v);
            }}
            onInitiateNewVisit={handleInitiateNewVisit}
          />
        );

      case 'visits':
        return (
          <VisitOrderManager
            onOpenPaymentModal={handleOpenPaymentForVisit}
            onOpenResultEntry={handleOpenResultEntry}
            initialPatientForNewVisit={newVisitPatient}
            onClearInitialPatient={() => setNewVisitPatient(null)}
          />
        );

      case 'payments':
        return (
          <PaymentManager
            visitForPaymentModal={visitForPayment}
            onClosePaymentModal={() => setVisitForPayment(null)}
          />
        );

      case 'catalogue':
        return <TestCatalogueManager />;

      case 'results':
        return (
          <ResultsManager
            initialOrderedTestId={resultOrderId}
            onClearInitialOrder={() => setResultOrderId(null)}
          />
        );

      case 'closing':
        return isSuperuser ? <SuperuserClosingReconciliation /> : null;

      case 'staff':
        return isSuperuser ? <StaffManager /> : null;

      case 'import':
        return isSuperuser ? <WordDocImporter /> : null;

      case 'audit':
        return isSuperuser ? <AuditLogViewer /> : null;

      default:
        return null;
    }
  };

  // While verifying Supabase Auth session, display diagnostic loading screen (never flash mock data)
  if (isAuthChecking) {
    return (
      <div
        style={{
          minHeight: '100vh',
          display: 'flex',
          flexDirection: 'column',
          alignItems: 'center',
          justifyContent: 'center',
          background: 'var(--bg-primary)',
          color: 'var(--text-primary)',
          gap: '1rem',
          padding: '1.5rem',
          textAlign: 'center',
        }}
      >
        <div
          style={{
            width: '56px',
            height: '56px',
            borderRadius: '50%',
            background: 'linear-gradient(135deg, rgba(16, 185, 129, 0.2), rgba(6, 182, 212, 0.2))',
            border: '1px solid rgba(16, 185, 129, 0.4)',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            color: 'var(--emerald-accent)',
            marginBottom: '0.5rem',
          }}
        >
          <Loader2 size={28} className="spin" />
        </div>
        <div style={{ fontSize: '1.1rem', fontWeight: 800, letterSpacing: '-0.02em' }}>
          MK MONGUNO DIAGNOSTIC LABORATORY
        </div>
        <div style={{ fontSize: '0.82rem', color: 'var(--text-secondary)', maxWidth: '340px', lineHeight: 1.4 }}>
          Verifying cryptographic authentication session with laboratory database...
        </div>
      </div>
    );
  }

  // If password recovery link was clicked, show password update modal
  if (isPasswordRecoveryActive) {
    return (
      <div
        style={{
          minHeight: '100vh',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          background: 'var(--bg-primary)',
          padding: '1.5rem',
        }}
      >
        <PasswordUpdateModal
          isOpen={true}
          onSuccess={async () => {
            isPasswordRecoveryRef.current = false;
            setIsPasswordRecoveryActive(false);
            const { data: profile, error: profileError } = await getStaffProfileForCurrentUser();
            if (profile && profile.is_active && !profileError) {
              applyAuthenticatedStaff(profile);
            } else {
              store.setAuthenticatedStaff(null);
              currentStaffRef.current = null;
              setCurrentStaff(null);
            }
          }}
          onCancel={async () => {
            isPasswordRecoveryRef.current = false;
            setIsPasswordRecoveryActive(false);
            await handleSignOut();
          }}
        />
      </div>
    );
  }

  // If no staff is authenticated, show LoginScreen
  if (!currentStaff) {
    return (
      <LoginScreen
        onLoginSuccess={(staff) => {
          applyAuthenticatedStaff(staff);
        }}
      />
    );
  }

  return (
    <div
      style={{
        minHeight: '100vh',
        background: 'var(--bg-primary)',
        backgroundImage:
          'radial-gradient(ellipse at 20% 0%, rgba(16, 185, 129, 0.08) 0%, transparent 55%), radial-gradient(ellipse at 80% 0%, rgba(6, 182, 212, 0.08) 0%, transparent 55%)',
      }}
    >
      {/* Top Navigation Header */}
      <Header
        currentStaff={currentStaff}
        settings={settings}
        onOpenClosingModal={() => setIsClosingModalOpen(true)}
        onOpenSettingsModal={() => setIsSettingsModalOpen(true)}
        onSignOut={handleSignOut}
        onOpenMobileMenu={() => setIsMobileDrawerOpen(true)}
      />

      {/* Tab Navigation (Desktop / Tablet) */}
      <nav className="nav-tabs no-print desktop-only">
        {visibleTabs.map((tab) => (
          <button
            key={tab.id}
            className={`nav-tab-btn ${activeTab === tab.id ? 'active' : ''}`}
            onClick={() => setActiveTab(tab.id)}
            id={`nav-tab-${tab.id}`}
          >
            <span style={{ fontSize: '1rem' }}>{tab.icon}</span>
            <span>{tab.label}</span>
          </button>
        ))}
      </nav>

      {/* Main Content Area */}
      <main style={{ minHeight: 'calc(100vh - 130px)', width: '100%', overflowX: 'hidden' }}>{renderContent()}</main>

      {/* Mobile Bottom Navigation Bar */}
      <div className="mobile-bottom-nav no-print" id="mobile-bottom-navigation">
        <button
          className={`mobile-bottom-nav-btn ${activeTab === 'patients' ? 'active' : ''}`}
          onClick={() => {
            setActiveTab('patients');
            setIsMobileDrawerOpen(false);
          }}
          id="mobile-bottom-tab-patients"
        >
          <span className="nav-icon" style={{ fontSize: '1.25rem' }}>🧑‍⚕️</span>
          <span>Patients</span>
        </button>

        <button
          className={`mobile-bottom-nav-btn ${activeTab === 'visits' ? 'active' : ''}`}
          onClick={() => {
            setActiveTab('visits');
            setIsMobileDrawerOpen(false);
          }}
          id="mobile-bottom-tab-visits"
        >
          <span className="nav-icon" style={{ fontSize: '1.25rem' }}>🔬</span>
          <span>Visits</span>
        </button>

        <button
          className={`mobile-bottom-nav-btn ${activeTab === 'payments' ? 'active' : ''}`}
          onClick={() => {
            setActiveTab('payments');
            setIsMobileDrawerOpen(false);
          }}
          id="mobile-bottom-tab-payments"
        >
          <span className="nav-icon" style={{ fontSize: '1.25rem' }}>💰</span>
          <span>Payments</span>
        </button>

        <button
          className={`mobile-bottom-nav-btn ${activeTab === 'results' ? 'active' : ''}`}
          onClick={() => {
            setActiveTab('results');
            setIsMobileDrawerOpen(false);
          }}
          id="mobile-bottom-tab-results"
        >
          <span className="nav-icon" style={{ fontSize: '1.25rem' }}>📄</span>
          <span>Results</span>
        </button>

        <button
          className={`mobile-bottom-nav-btn ${isMobileDrawerOpen ? 'active' : ''}`}
          onClick={() => setIsMobileDrawerOpen(!isMobileDrawerOpen)}
          id="mobile-bottom-tab-more"
        >
          <span className="nav-icon" style={{ fontSize: '1.25rem' }}>☰</span>
          <span>Menu</span>
        </button>
      </div>

      {/* Mobile Navigation Drawer */}
      {isMobileDrawerOpen && (
        <div
          className="mobile-drawer-overlay no-print"
          onClick={() => setIsMobileDrawerOpen(false)}
          id="mobile-nav-drawer-overlay"
        >
          <div
            className="mobile-drawer"
            onClick={(e) => e.stopPropagation()}
            id="mobile-nav-drawer"
          >
            <div className="mobile-drawer-header">
              <div style={{ display: 'flex', alignItems: 'center', gap: '0.65rem' }}>
                <span style={{ fontSize: '1.2rem' }}>🔬</span>
                <div>
                  <div style={{ fontSize: '0.95rem', fontWeight: 800 }}>Laboratory Menu</div>
                  <div style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>
                    {currentStaff.full_name} ({currentStaff.role === 'superuser' ? 'Director' : 'Staff'})
                  </div>
                </div>
              </div>
              <button
                onClick={() => setIsMobileDrawerOpen(false)}
                className="btn btn-secondary btn-sm"
                style={{ padding: '0.35rem 0.6rem' }}
              >
                ✕
              </button>
            </div>

            <div className="mobile-drawer-body">
              <div style={{ fontSize: '0.7rem', fontWeight: 700, color: 'var(--text-muted)', textTransform: 'uppercase', padding: '0.25rem 0.5rem' }}>
                Navigation
              </div>

              {visibleTabs.map((tab) => (
                <button
                  key={tab.id}
                  className={`mobile-drawer-item ${activeTab === tab.id ? 'active' : ''}`}
                  onClick={() => {
                    setActiveTab(tab.id);
                    setIsMobileDrawerOpen(false);
                  }}
                  id={`drawer-tab-${tab.id}`}
                >
                  <span style={{ fontSize: '1.2rem' }}>{tab.icon}</span>
                  <span>{tab.label}</span>
                </button>
              ))}

              <div style={{ height: '1px', background: 'var(--border-light)', margin: '0.5rem 0' }} />

              <div style={{ fontSize: '0.7rem', fontWeight: 700, color: 'var(--text-muted)', textTransform: 'uppercase', padding: '0.25rem 0.5rem' }}>
                Actions & Quick Links
              </div>

              {currentStaff?.role === 'normal_user' && (
                <button
                  className="mobile-drawer-item"
                  onClick={() => {
                    setIsMobileDrawerOpen(false);
                    setIsClosingModalOpen(true);
                  }}
                >
                  <span style={{ fontSize: '1.1rem' }}>🏦</span>
                  <span>Submit Daily Closing</span>
                </button>
              )}

              {isSuperuser && (
                <button
                  className="mobile-drawer-item"
                  onClick={() => {
                    setIsMobileDrawerOpen(false);
                    setIsSettingsModalOpen(true);
                  }}
                >
                  <span style={{ fontSize: '1.1rem' }}>⚙️</span>
                  <span>Laboratory Settings</span>
                </button>
              )}

              <button
                className="mobile-drawer-item"
                style={{ color: 'var(--rose-danger)' }}
                onClick={async () => {
                  setIsMobileDrawerOpen(false);
                  await handleSignOut();
                }}
              >
                <span style={{ fontSize: '1.1rem' }}>🚪</span>
                <span>Sign Out</span>
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Normal Staff Daily Closing Modal */}
      {currentStaff?.role === 'normal_user' && (
        <NormalStaffClosingModal
          isOpen={isClosingModalOpen}
          onClose={() => setIsClosingModalOpen(false)}
          currentStaff={currentStaff}
        />
      )}

      {/* Lab Settings Modal (Superuser Only) */}
      {isSuperuser && (
        <LabSettingsModal
          isOpen={isSettingsModalOpen}
          onClose={() => setIsSettingsModalOpen(false)}
        />
      )}
    </div>
  );
}

export default App;
