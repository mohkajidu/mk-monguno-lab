import { useState, useEffect, useCallback } from 'react';
import './styles/index.css';

import { store } from './lib/store';
import { signOut, getStaffProfileForCurrentUser } from './lib/dataAccess';
import { supabase, isSupabaseConfigured } from './lib/supabase';
import type { StaffProfile, LabSettings, PatientVisit, Patient } from './types';

// Layout & Auth
import { Header } from './components/layout/Header';
import { LoginScreen } from './components/auth/LoginScreen';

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
  const [currentStaff, setCurrentStaff] = useState<StaffProfile | null>(store.getCurrentStaff());
  const [settings, setSettings] = useState<LabSettings>(store.getSettings());
  const [activeTab, setActiveTab] = useState<TabId>('patients');
  const [isClosingModalOpen, setIsClosingModalOpen] = useState(false);
  const [isSettingsModalOpen, setIsSettingsModalOpen] = useState(false);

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

  // Supabase Auth session synchronization
  useEffect(() => {
    if (!isSupabaseConfigured || !supabase) return;

    // Check initial session
    supabase.auth.getSession().then(({ data: { session } }) => {
      if (!session) {
        store.setAuthenticatedStaff(null);
        setCurrentStaff(null);
      } else {
        getStaffProfileForCurrentUser().then(({ data: profile }) => {
          if (profile && profile.is_active) {
            store.setAuthenticatedStaff(profile);
            setCurrentStaff(profile);
          } else {
            store.setAuthenticatedStaff(null);
            setCurrentStaff(null);
          }
        });
      }
    });

    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange(async (event, session) => {
      if (event === 'SIGNED_OUT' || !session) {
        store.setAuthenticatedStaff(null);
        setCurrentStaff(null);
      } else if (event === 'SIGNED_IN' || event === 'TOKEN_REFRESHED') {
        const { data: profile } = await getStaffProfileForCurrentUser();
        if (profile && profile.is_active) {
          store.setAuthenticatedStaff(profile);
          setCurrentStaff(profile);
        } else {
          store.setAuthenticatedStaff(null);
          setCurrentStaff(null);
        }
      }
    });

    return () => {
      subscription.unsubscribe();
    };
  }, []);

  const handleSignOut = async () => {
    if (isSupabaseConfigured) {
      await signOut();
    }
    store.setAuthenticatedStaff(null);
    setCurrentStaff(null);
  };

  const isSuperuser = currentStaff?.role === 'superuser';

  // Auto-redirect superuser to dashboard on login
  useEffect(() => {
    if (isSuperuser && activeTab === 'patients') {
      setActiveTab('dashboard');
    } else if (!isSuperuser && activeTab === 'dashboard') {
      setActiveTab('patients');
    }
  }, [isSuperuser, activeTab]);

  // Compute visible navigation tabs
  const visibleTabs = ALL_TABS.filter((tab) => {
    if (tab.superuserOnly && !isSuperuser) return false;
    return true;
  });

  // Cross-panel navigation helpers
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
        return isSuperuser ? <SuperuserDashboard /> : null;

      case 'patients':
        return (
          <PatientManagement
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

  // If Supabase is configured and no staff is authenticated, show LoginScreen
  if (isSupabaseConfigured && !currentStaff) {
    return (
      <LoginScreen
        onLoginSuccess={(staff) => {
          store.setAuthenticatedStaff(staff);
          setCurrentStaff(staff);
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
      />

      {/* Tab Navigation */}
      <nav className="nav-tabs no-print">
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
      <main style={{ minHeight: 'calc(100vh - 130px)' }}>{renderContent()}</main>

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
