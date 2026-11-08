import React, { useState } from 'react';
import {
  Plus,
  Search,
  FlaskConical,
  CreditCard,
  X,
  ChevronRight,
  Printer,
} from 'lucide-react';
import { store } from '../../lib/store';
import type { Patient, PatientVisit } from '../../types';
import { formatCurrency, sumMoney } from '../../lib/calculations';
import { DiagnosticReportModal } from '../results/DiagnosticReportModal';

interface VisitOrderManagerProps {
  onOpenPaymentModal: (visit: PatientVisit) => void;
  onOpenResultEntry: (orderedTestId: string) => void;
  initialPatientForNewVisit?: Patient | null;
  onClearInitialPatient?: () => void;
}

export const VisitOrderManager: React.FC<VisitOrderManagerProps> = ({
  onOpenPaymentModal,
  onOpenResultEntry,
  initialPatientForNewVisit,
  onClearInitialPatient,
}) => {
  const currentStaff = store.getCurrentStaff();
  const settings = store.getSettings();

  const [searchQuery, setSearchQuery] = useState('');
  const [statusFilter, setStatusFilter] = useState<string>('all');
  const [selectedVisit, setSelectedVisit] = useState<PatientVisit | null>(null);
  const [selectedVisitForReport, setSelectedVisitForReport] = useState<PatientVisit | null>(null);

  // New Visit Modal
  const [isNewVisitOpen, setIsNewVisitOpen] = useState(Boolean(initialPatientForNewVisit));
  const [selectedPatientId, setSelectedPatientId] = useState<string>(
    initialPatientForNewVisit?.id || ''
  );
  const [patientSearchQuery, setPatientSearchQuery] = useState('');
  const [testCatalogueSearch, setTestCatalogueSearch] = useState('');
  const [selectedTestIds, setSelectedTestIds] = useState<string[]>([]);
  const [visitNotes, setVisitNotes] = useState('');
  const [newVisitError, setNewVisitError] = useState<string | null>(null);
  const [isCreatingVisit, setIsCreatingVisit] = useState(false);

  const visits = store.getVisits();
  const patients = store.getPatients();
  const availableTests = store.getLabTests(false); // Active tests only

  // Sync data from Supabase on mount
  React.useEffect(() => {
    store.syncPatientsFromSupabase();
    store.syncLabTestsFromSupabase();
    store.syncVisitsFromSupabase();
  }, []);

  // If initial patient prop changed
  React.useEffect(() => {
    if (initialPatientForNewVisit) {
      setSelectedPatientId(initialPatientForNewVisit.id);
      setIsNewVisitOpen(true);
    }
  }, [initialPatientForNewVisit]);

  const filteredVisits = visits.filter((v) => {
    const matchesSearch =
      v.visit_number.toLowerCase().includes(searchQuery.toLowerCase()) ||
      v.patient?.full_name.toLowerCase().includes(searchQuery.toLowerCase()) ||
      v.patient?.patient_number.toLowerCase().includes(searchQuery.toLowerCase());
    const matchesStatus = statusFilter === 'all' || v.status === statusFilter;
    return matchesSearch && matchesStatus;
  });

  const filteredPatientsList = patients.filter((p) => {
    const q = patientSearchQuery.trim().toLowerCase();
    if (!q) return true;
    const isNum = /^\d+$/.test(q);
    const numVal = isNum ? parseInt(q, 10) : null;
    return (
      p.full_name.toLowerCase().includes(q) ||
      p.patient_number.toLowerCase().includes(q) ||
      (p.phone && p.phone.toLowerCase().includes(q)) ||
      (p.raw_age_input && p.raw_age_input.toLowerCase().includes(q)) ||
      (numVal !== null && p.age_years === numVal)
    );
  }).slice(0, 50);

  const filteredAvailableTests = availableTests.filter((t) => {
    const q = testCatalogueSearch.trim().toLowerCase();
    if (!q) return true;
    return (
      t.name.toLowerCase().includes(q) ||
      t.code.toLowerCase().includes(q) ||
      (t.category && t.category.toLowerCase().includes(q))
    );
  });

  const handleOpenNewVisit = () => {
    setSelectedPatientId(initialPatientForNewVisit?.id || '');
    setPatientSearchQuery('');
    setTestCatalogueSearch('');
    setSelectedTestIds([]);
    setVisitNotes('');
    setNewVisitError(null);
    setIsNewVisitOpen(true);
  };

  const handleCloseNewVisit = () => {
    setIsNewVisitOpen(false);
    setPatientSearchQuery('');
    setTestCatalogueSearch('');
    if (onClearInitialPatient) onClearInitialPatient();
  };

  const handleToggleTest = (testId: string) => {
    if (selectedTestIds.includes(testId)) {
      setSelectedTestIds(selectedTestIds.filter((id) => id !== testId));
    } else {
      setSelectedTestIds([...selectedTestIds, testId]);
    }
  };

  // Calculate live total payable
  const calculatedTotal = sumMoney(
    ...availableTests
      .filter((t) => selectedTestIds.includes(t.id))
      .map((t) => t.current_price ?? 0)
  );

  const handleCreateVisit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (isCreatingVisit) return;
    setNewVisitError(null);

    if (!selectedPatientId) {
      setNewVisitError('Please select a registered patient.');
      return;
    }
    if (selectedTestIds.length === 0) {
      setNewVisitError('Please select at least one laboratory test.');
      return;
    }

    setIsCreatingVisit(true);
    try {
      const created = await store.createVisitWithOrders(
        selectedPatientId,
        selectedTestIds,
        visitNotes.trim() || undefined
      );
      handleCloseNewVisit();
      setSelectedVisit(created);
    } catch (err: unknown) {
      setNewVisitError(err instanceof Error ? err.message : 'Failed to create visit.');
    } finally {
      setIsCreatingVisit(false);
    }
  };


  return (
    <div style={{ padding: '1.5rem', maxWidth: '1400px', margin: '0 auto' }}>
      {/* Top Bar */}
      <div
        className="no-print"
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
          <h2 style={{ fontSize: '1.5rem', fontWeight: 800 }}>Laboratory Visits & Test Orders</h2>
          <p style={{ color: 'var(--text-secondary)', fontSize: '0.875rem' }}>
            Multi-test patient visits, price snapshots, billing balances, and ordered test tracking.
          </p>
        </div>

        <button onClick={handleOpenNewVisit} className="btn btn-primary">
          <Plus size={16} />
          <span>Create New Visit & Order Tests</span>
        </button>
      </div>

      {/* Filter Row — Excluded from print */}
      <div
        className="glass-panel no-print"
        style={{
          padding: '1rem',
          marginBottom: '1.5rem',
          display: 'flex',
          flexWrap: 'wrap',
          gap: '1rem',
          alignItems: 'center',
          justifyContent: 'space-between',
        }}
      >
        <div style={{ position: 'relative', flex: '1 1 240px', maxWidth: '380px', minWidth: '0' }}>
          <Search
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
            type="text"
            placeholder="Search visit #, patient name or ID..."
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            className="form-input"
            style={{ paddingLeft: '2.4rem' }}
          />
        </div>

        <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
          <span style={{ fontSize: '0.8rem', color: 'var(--text-secondary)', fontWeight: 600 }}>Status:</span>
          <select
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value)}
            className="form-select"
            style={{ width: '150px' }}
          >
            <option value="all">All Visits</option>
            <option value="registered">Registered</option>
            <option value="in_progress">In Progress</option>
            <option value="completed">Completed</option>
          </select>
        </div>
      </div>

      {/* Layout: Visits Table on Left, Visit Detail on Right — Excluded from print */}
      <div
        className={selectedVisit ? "grid-split-view-rev no-print" : "no-print"}
        style={{
          display: 'grid',
          gridTemplateColumns: selectedVisit ? undefined : '1fr',
          gap: '1.25rem',
          alignItems: 'start',
        }}
      >
        {/* Visits List */}
        <div className="glass-panel" style={{ overflow: 'hidden' }}>
          <div className="table-responsive">
            <table className="data-table">
              <thead>
                <tr>
                  <th>Visit ID</th>
                  <th>Patient Name & ID</th>
                  <th>Date</th>
                  <th>Tests Ordered</th>
                  <th>Total Payable</th>
                  <th>Paid & Balance</th>
                  <th>Action</th>
                </tr>
              </thead>
              <tbody>
                {filteredVisits.length === 0 ? (
                  <tr>
                    <td colSpan={7} style={{ textAlign: 'center', padding: '2.5rem', color: 'var(--text-muted)' }}>
                      No visits recorded. Click "Create New Visit" to register patient tests.
                    </td>
                  </tr>
                ) : (
                  filteredVisits.map((v) => {
                    const isSelected = selectedVisit?.id === v.id;
                    return (
                      <tr
                        key={v.id}
                        onClick={() => setSelectedVisit(store.getVisitById(v.id) || v)}
                        style={{
                          cursor: 'pointer',
                          background: isSelected ? 'var(--bg-elevated)' : undefined,
                        }}
                      >
                        <td>
                          <span className="code-tag">{v.visit_number}</span>
                        </td>
                        <td>
                          <div style={{ fontWeight: 700 }}>{v.patient?.full_name || 'Unknown Patient'}</div>
                          <span className="code-tag" style={{ fontSize: '0.72rem' }}>
                            {v.patient?.patient_number}
                          </span>
                        </td>
                        <td style={{ fontSize: '0.82rem', whiteSpace: 'nowrap' }}>{v.visit_date}</td>
                        <td>
                          <span className="badge badge-info">{v.ordered_tests?.length || 0} Tests</span>
                        </td>
                        <td style={{ fontWeight: 700 }}>
                          {formatCurrency(v.total_amount, settings.currency_symbol)}
                        </td>
                        <td>
                          <div>
                            <span style={{ fontSize: '0.8rem', color: 'var(--emerald-accent)', fontWeight: 600 }}>
                              Paid: {formatCurrency(v.paid_amount, settings.currency_symbol)}
                            </span>
                          </div>
                          {v.balance_amount > 0 ? (
                            <span className="badge badge-warning" style={{ fontSize: '0.7rem' }}>
                              Due: {formatCurrency(v.balance_amount, settings.currency_symbol)}
                            </span>
                          ) : (
                            <span className="badge badge-success" style={{ fontSize: '0.7rem' }}>
                              Fully Cleared
                            </span>
                          )}
                        </td>
                        <td>
                          <button
                            onClick={(e) => {
                              e.stopPropagation();
                              setSelectedVisit(store.getVisitById(v.id) || v);
                            }}
                            className="btn btn-secondary btn-sm"
                          >
                            <span>Inspect</span>
                            <ChevronRight size={13} />
                          </button>
                        </td>
                      </tr>
                    );
                  })
                )}
              </tbody>
            </table>
          </div>
        </div>

        {/* Selected Visit Inspector Sidebar */}
        {selectedVisit && (
          <div className="glass-panel" style={{ padding: '1.25rem' }}>
            {/* Mobile Return to List Button */}
            <div className="mobile-only" style={{ marginBottom: '0.65rem' }}>
              <button
                type="button"
                onClick={() => setSelectedVisit(null)}
                className="btn btn-secondary btn-sm"
                style={{ display: 'flex', alignItems: 'center', gap: '0.35rem' }}
              >
                <span>← Back to Visits List</span>
              </button>
            </div>

            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '1rem' }}>
              <div>
                <span className="code-tag">{selectedVisit.visit_number}</span>
                <h3 style={{ fontSize: '1.15rem', fontWeight: 800, marginTop: '0.2rem' }}>
                  {selectedVisit.patient?.full_name}
                </h3>
                <span style={{ fontSize: '0.75rem', color: 'var(--text-muted)' }}>
                  ID: {selectedVisit.patient?.patient_number} • Date: {selectedVisit.visit_date}
                </span>
              </div>
              <button onClick={() => setSelectedVisit(null)} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>

            {/* Financial Summary Box */}
            <div
              style={{
                background: 'var(--bg-input)',
                padding: '1rem',
                borderRadius: 'var(--radius-md)',
                marginBottom: '1.25rem',
                border: '1px solid var(--border-light)',
              }}
            >
              <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: '0.35rem', fontSize: '0.85rem' }}>
                <span style={{ color: 'var(--text-secondary)' }}>Total Bill:</span>
                <span style={{ fontWeight: 700 }}>{formatCurrency(selectedVisit.total_amount, settings.currency_symbol)}</span>
              </div>
              <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: '0.35rem', fontSize: '0.85rem' }}>
                <span style={{ color: 'var(--text-secondary)' }}>Paid Amount:</span>
                <span style={{ fontWeight: 700, color: 'var(--emerald-accent)' }}>
                  {formatCurrency(selectedVisit.paid_amount, settings.currency_symbol)}
                </span>
              </div>
              <div style={{ display: 'flex', justifyContent: 'space-between', paddingTop: '0.35rem', borderTop: '1px solid var(--border-light)', fontSize: '0.95rem' }}>
                <span style={{ fontWeight: 600 }}>Balance Due:</span>
                <span
                  style={{
                    fontWeight: 800,
                    color: selectedVisit.balance_amount > 0 ? 'var(--amber-warning)' : 'var(--emerald-accent)',
                  }}
                >
                  {formatCurrency(selectedVisit.balance_amount, settings.currency_symbol)}
                </span>
              </div>

              {selectedVisit.balance_amount > 0 && (
                <button
                  onClick={() => onOpenPaymentModal(selectedVisit)}
                  className="btn btn-primary btn-sm"
                  style={{ width: '100%', marginTop: '0.85rem' }}
                >
                  <CreditCard size={14} />
                  <span>Record Payment for Balance</span>
                </button>
              )}
              <button
                type="button"
                onClick={() => setSelectedVisitForReport(selectedVisit)}
                className="btn btn-secondary btn-sm"
                style={{ width: '100%', marginTop: '0.5rem' }}
                title="Print Laboratory Diagnostic Report for this Visit"
              >
                <Printer size={14} />
                <span>Print Diagnostic Report</span>
              </button>
            </div>

            {/* Ordered Tests List with Result Triggers */}
            <h4 style={{ fontSize: '0.85rem', fontWeight: 700, color: 'var(--text-muted)', textTransform: 'uppercase', marginBottom: '0.5rem' }}>
              Ordered Investigations ({selectedVisit.ordered_tests?.length || 0})
            </h4>

            <div style={{ display: 'flex', flexDirection: 'column', gap: '0.5rem', maxHeight: '350px', overflowY: 'auto' }}>
              {selectedVisit.ordered_tests?.map((ot) => (
                <div
                  key={ot.id}
                  style={{
                    padding: '0.75rem',
                    background: 'var(--bg-input)',
                    borderRadius: 'var(--radius-sm)',
                    border: '1px solid var(--border-light)',
                  }}
                >
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start' }}>
                    <div>
                      <div style={{ fontWeight: 700, fontSize: '0.88rem' }}>{ot.test_name}</div>
                      <span className="code-tag" style={{ fontSize: '0.7rem' }}>{ot.test_code}</span>
                    </div>
                    <span style={{ fontWeight: 700, fontSize: '0.85rem', color: 'var(--emerald-accent)' }}>
                      {formatCurrency(ot.price_snapshot, settings.currency_symbol)}
                    </span>
                  </div>

                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginTop: '0.5rem' }}>
                    <span
                      className={`badge ${
                        ot.status === 'completed'
                          ? 'badge-success'
                          : ot.status === 'in_progress'
                          ? 'badge-info'
                          : 'badge-neutral'
                      }`}
                      style={{ fontSize: '0.7rem' }}
                    >
                      {ot.status}
                    </span>

                    {(currentStaff?.can_enter_results || currentStaff?.role === 'superuser') && (
                      <button
                        onClick={() => onOpenResultEntry(ot.id)}
                        className="btn btn-secondary btn-sm"
                        style={{ padding: '0.2rem 0.5rem', fontSize: '0.75rem' }}
                      >
                        <FlaskConical size={12} />
                        <span>Enter / View Result</span>
                      </button>
                    )}
                  </div>
                </div>
              ))}
            </div>
          </div>
        )}
      </div>

      {/* Universal Printable Diagnostic Laboratory Report */}
      {selectedVisitForReport && (
        <DiagnosticReportModal
          visit={selectedVisitForReport}
          onClose={() => setSelectedVisitForReport(null)}
        />
      )}

      {/* Create New Visit Modal */}
      {isNewVisitOpen && (
        <div className="modal-overlay" onClick={handleCloseNewVisit}>
          <div className="modal-content" style={{ maxWidth: '680px' }} onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3 style={{ fontSize: '1.15rem', fontWeight: 700 }}>New Clinical Visit & Test Order</h3>
              <button onClick={handleCloseNewVisit} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>
            <form onSubmit={handleCreateVisit}>
              <div className="modal-body">
                {newVisitError && (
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
                    {newVisitError}
                  </div>
                )}

                {/* Searchable Patient Selection */}
                <div className="form-group">
                  <label className="form-label">Select Registered Patient *</label>
                  {selectedPatientId ? (
                    (() => {
                      const selPatient = patients.find((p) => p.id === selectedPatientId);
                      return selPatient ? (
                        <div
                          style={{
                            padding: '0.85rem 1rem',
                            borderRadius: 'var(--radius-md)',
                            border: '1px solid var(--emerald-accent)',
                            background: 'rgba(16, 185, 129, 0.08)',
                            display: 'flex',
                            justifyContent: 'space-between',
                            alignItems: 'center',
                            gap: '0.75rem',
                          }}
                        >
                          <div>
                            <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem', marginBottom: '0.25rem', flexWrap: 'wrap' }}>
                              <span className="code-tag" style={{ background: 'var(--emerald-accent)', color: '#fff', fontWeight: 700 }}>
                                {selPatient.patient_number}
                              </span>
                              <span style={{ fontWeight: 800, fontSize: '0.95rem' }}>{selPatient.full_name}</span>
                              <span className={`role-badge ${selPatient.age_category === 'Child' ? 'normal' : 'superuser'}`} style={{ fontSize: '0.65rem' }}>
                                {selPatient.age_category || 'Adult'}
                              </span>
                              <span style={{ fontSize: '0.75rem', color: 'var(--text-secondary)' }}>
                                ({selPatient.gender})
                              </span>
                            </div>
                            <div style={{ fontSize: '0.8rem', color: 'var(--text-secondary)' }}>
                              📞 {selPatient.phone || 'No phone recorded'} {selPatient.address ? `• 📍 ${selPatient.address}` : ''}
                            </div>
                          </div>
                          <button
                            type="button"
                            onClick={() => {
                              setSelectedPatientId('');
                              setPatientSearchQuery('');
                            }}
                            className="btn btn-secondary btn-sm"
                            style={{ display: 'flex', alignItems: 'center', gap: '0.35rem', whiteSpace: 'nowrap' }}
                          >
                            <X size={14} /> Change
                          </button>
                        </div>
                      ) : null;
                    })()
                  ) : (
                    <div>
                      <div style={{ position: 'relative', marginBottom: '0.45rem' }}>
                        <Search
                          size={16}
                          style={{
                            position: 'absolute',
                            left: '0.75rem',
                            top: '50%',
                            transform: 'translateY(-50%)',
                            color: 'var(--text-muted)',
                          }}
                        />
                        <input
                          type="text"
                          placeholder="Search patient by name, ID (e.g. MKM-...), or phone..."
                          value={patientSearchQuery}
                          onChange={(e) => setPatientSearchQuery(e.target.value)}
                          className="form-input"
                          style={{
                            paddingLeft: '2.4rem',
                            paddingRight: patientSearchQuery ? '2.4rem' : '0.75rem',
                          }}
                          autoFocus
                        />
                        {patientSearchQuery && (
                          <button
                            type="button"
                            onClick={() => setPatientSearchQuery('')}
                            style={{
                              position: 'absolute',
                              right: '0.75rem',
                              top: '50%',
                              transform: 'translateY(-50%)',
                              background: 'none',
                              border: 'none',
                              color: 'var(--text-muted)',
                              cursor: 'pointer',
                            }}
                          >
                            <X size={15} />
                          </button>
                        )}
                      </div>

                      <div
                        style={{
                          maxHeight: '190px',
                          overflowY: 'auto',
                          border: '1px solid var(--border-light)',
                          borderRadius: 'var(--radius-md)',
                          background: 'var(--bg-input)',
                        }}
                      >
                        {filteredPatientsList.length === 0 ? (
                          <div
                            style={{
                              padding: '1rem',
                              textAlign: 'center',
                              color: 'var(--text-muted)',
                              fontSize: '0.85rem',
                            }}
                          >
                            {patientSearchQuery
                              ? `No registered patients found matching "${patientSearchQuery}".`
                              : 'No patients found. Please register the patient in Patients tab.'}
                          </div>
                        ) : (
                          filteredPatientsList.map((p) => (
                            <div
                              key={p.id}
                              onClick={() => {
                                setSelectedPatientId(p.id);
                                setPatientSearchQuery('');
                              }}
                              style={{
                                padding: '0.65rem 0.85rem',
                                borderBottom: '1px solid var(--border-light)',
                                cursor: 'pointer',
                                display: 'flex',
                                justifyContent: 'space-between',
                                alignItems: 'center',
                              }}
                              onMouseEnter={(e) => (e.currentTarget.style.background = 'rgba(255, 255, 255, 0.05)')}
                              onMouseLeave={(e) => (e.currentTarget.style.background = 'transparent')}
                            >
                              <div>
                                <div style={{ display: 'flex', alignItems: 'center', gap: '0.45rem', flexWrap: 'wrap' }}>
                                  <span className="code-tag" style={{ fontSize: '0.72rem' }}>
                                    {p.patient_number}
                                  </span>
                                  <span style={{ fontWeight: 700, fontSize: '0.88rem' }}>{p.full_name}</span>
                                  <span style={{ fontSize: '0.72rem', color: 'var(--text-secondary)' }}>
                                    ({p.gender})
                                  </span>
                                </div>
                                <div style={{ fontSize: '0.75rem', color: 'var(--text-muted)', marginTop: '0.15rem' }}>
                                  📞 {p.phone || 'No phone'} • Age: {p.age_years !== undefined && p.age_years !== null ? `${p.age_years} yrs` : (p.raw_age_input || p.age_category || 'N/A')}
                                </div>
                              </div>
                              <span style={{ fontSize: '0.75rem', fontWeight: 700, color: 'var(--cyan-accent)' }}>
                                Select →
                              </span>
                            </div>
                          ))
                        )}
                      </div>
                    </div>
                  )}
                </div>

                {/* Test Selector with Search and Live Price Preview */}
                <div className="form-group">
                  <div
                    style={{
                      display: 'flex',
                      justifyContent: 'space-between',
                      alignItems: 'center',
                      marginBottom: '0.35rem',
                    }}
                  >
                    <label className="form-label" style={{ margin: 0 }}>
                      Select Tests from Catalogue ({selectedTestIds.length} chosen)
                    </label>
                    <span style={{ fontSize: '0.85rem', fontWeight: 800, color: 'var(--emerald-accent)' }}>
                      Total: {formatCurrency(calculatedTotal, settings.currency_symbol)}
                    </span>
                  </div>

                  {/* Test Catalogue Live Search */}
                  <div style={{ position: 'relative', marginBottom: '0.45rem' }}>
                    <Search
                      size={15}
                      style={{
                        position: 'absolute',
                        left: '0.7rem',
                        top: '50%',
                        transform: 'translateY(-50%)',
                        color: 'var(--text-muted)',
                      }}
                    />
                    <input
                      type="text"
                      placeholder="Search tests by name, code (e.g. FBS), or category..."
                      value={testCatalogueSearch}
                      onChange={(e) => setTestCatalogueSearch(e.target.value)}
                      className="form-input"
                      style={{
                        paddingLeft: '2.2rem',
                        paddingRight: testCatalogueSearch ? '2.2rem' : '0.65rem',
                        paddingBlock: '0.4rem',
                        fontSize: '0.85rem',
                      }}
                    />
                    {testCatalogueSearch && (
                      <button
                        type="button"
                        onClick={() => setTestCatalogueSearch('')}
                        style={{
                          position: 'absolute',
                          right: '0.65rem',
                          top: '50%',
                          transform: 'translateY(-50%)',
                          background: 'none',
                          border: 'none',
                          color: 'var(--text-muted)',
                          cursor: 'pointer',
                        }}
                      >
                        <X size={15} />
                      </button>
                    )}
                  </div>

                  <div
                    style={{
                      maxHeight: '260px',
                      overflowY: 'auto',
                      border: '1px solid var(--border-light)',
                      borderRadius: 'var(--radius-md)',
                      background: 'var(--bg-input)',
                      padding: '0.5rem',
                    }}
                  >
                    {filteredAvailableTests.length === 0 ? (
                      <div style={{ padding: '1rem', textAlign: 'center', color: 'var(--text-muted)', fontSize: '0.85rem' }}>
                        {testCatalogueSearch
                          ? `No tests match "${testCatalogueSearch}". Clear search to view all tests.`
                          : 'No active tests found in catalogue. Please have the superuser add tests.'}
                      </div>
                    ) : (
                      filteredAvailableTests.map((t) => {
                        const isChecked = selectedTestIds.includes(t.id);
                        return (
                          <div
                            key={t.id}
                            onClick={() => handleToggleTest(t.id)}
                            style={{
                              padding: '0.55rem 0.75rem',
                              borderRadius: 'var(--radius-sm)',
                              display: 'flex',
                              alignItems: 'center',
                              justifyContent: 'space-between',
                              cursor: 'pointer',
                              minHeight: '44px',
                              background: isChecked ? 'rgba(16, 185, 129, 0.12)' : 'transparent',
                              borderBottom: '1px solid var(--border-light)',
                            }}
                          >
                            <div style={{ display: 'flex', alignItems: 'center', gap: '0.6rem' }}>
                              <input
                                type="checkbox"
                                checked={isChecked}
                                onChange={() => {}} // Handled by parent div
                                style={{ cursor: 'pointer' }}
                              />
                              <div>
                                <span style={{ fontWeight: 600, fontSize: '0.88rem' }}>{t.name}</span>
                                <span className="code-tag" style={{ marginLeft: '0.4rem', fontSize: '0.7rem' }}>
                                  {t.code}
                                </span>
                                {t.category && (
                                  <span style={{ marginLeft: '0.4rem', fontSize: '0.7rem', color: 'var(--text-muted)' }}>
                                    ({t.category})
                                  </span>
                                )}
                              </div>
                            </div>
                            <span style={{ fontWeight: 700, color: 'var(--emerald-accent)', fontSize: '0.88rem' }}>
                              {formatCurrency(t.current_price ?? 0, settings.currency_symbol)}
                            </span>
                          </div>
                        );
                      })
                    )}
                  </div>
                </div>

                <div className="form-group">
                  <label className="form-label">Clinical Notes / Referring Physician</label>
                  <input
                    type="text"
                    placeholder="e.g. Referred by Dr. Garba for malaria & typhoid screening"
                    value={visitNotes}
                    onChange={(e) => setVisitNotes(e.target.value)}
                    className="form-input"
                  />
                </div>
              </div>

              <div className="modal-footer" style={{ justifyContent: 'space-between' }}>
                <div style={{ fontSize: '1.05rem', fontWeight: 800 }}>
                  Order Total: <span style={{ color: 'var(--emerald-accent)' }}>{formatCurrency(calculatedTotal, settings.currency_symbol)}</span>
                </div>
                <div style={{ display: 'flex', gap: '0.5rem' }}>
                  <button type="button" onClick={handleCloseNewVisit} className="btn btn-secondary">
                    Cancel
                  </button>
                  <button type="submit" className="btn btn-primary" disabled={isCreatingVisit}>
                    {isCreatingVisit ? 'Creating Visit & Locking Prices...' : 'Create Visit & Lock Prices'}
                  </button>
                </div>
              </div>
            </form>
          </div>
        </div>
      )}
    </div>
  );
};
