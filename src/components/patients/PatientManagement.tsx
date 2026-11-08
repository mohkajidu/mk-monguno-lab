import React, { useState } from 'react';
import {
  Search,
  UserPlus,
  Phone,
  Calendar,
  AlertCircle,
  ChevronRight,
  X,
  Edit2,
  Printer,
} from 'lucide-react';
import { store } from '../../lib/store';
import type { Patient, PatientVisit, GenderType } from '../../types';
import { formatCurrency } from '../../lib/calculations';
import { DiagnosticReportModal } from '../results/DiagnosticReportModal';

interface PatientManagementProps {
  initialSelectedPatientId?: string | null;
  onClearInitialSelectedPatient?: () => void;
  onSelectVisitForDetails?: (visitId: string) => void;
  onInitiateNewVisit?: (patient: Patient) => void;
}

export const PatientManagement: React.FC<PatientManagementProps> = ({
  initialSelectedPatientId,
  onClearInitialSelectedPatient,
  onSelectVisitForDetails,
  onInitiateNewVisit,
}) => {
  const [searchQuery, setSearchQuery] = useState('');
  const [selectedPatient, setSelectedPatient] = useState<Patient | null>(null);
  const [isRegisterOpen, setIsRegisterOpen] = useState(false);
  const [isEditOpen, setIsEditOpen] = useState(false);
  const [selectedVisitForReport, setSelectedVisitForReport] = useState<PatientVisit | null>(null);

  // Sync patients on mount and react to initialSelectedPatientId
  React.useEffect(() => {
    store.syncPatientsFromSupabase();
  }, []);

  React.useEffect(() => {
    if (initialSelectedPatientId) {
      const target = store.findPatientById(initialSelectedPatientId);
      if (target) {
        setSelectedPatient(target);
      }
    }
  }, [initialSelectedPatientId]);

  const currentStaff = store.getCurrentStaff();
  const isSuperuser = currentStaff?.role === 'superuser';

  // Form State
  const [fullName, setFullName] = useState('');
  const [phone, setPhone] = useState('');
  const [ageYears, setAgeYears] = useState<string>('');
  const [rawAgeInput, setRawAgeInput] = useState<string>('');
  const [gender, setGender] = useState<GenderType>('Male');
  const [email, setEmail] = useState('');
  const [address, setAddress] = useState('');
  const [emergencyContact, setEmergencyContact] = useState('');

  // Duplicate Check Modal State
  const [duplicateWarning, setDuplicateWarning] = useState<{
    exactMatch?: Patient;
    ambiguousMatches: Patient[];
  } | null>(null);
  const [isRegistering, setIsRegistering] = useState(false);

  const patients = store.searchPatients(searchQuery);
  const settings = store.getSettings();

  const handleOpenRegister = () => {
    setFullName('');
    setPhone('');
    setAgeYears('');
    setRawAgeInput('');
    setGender('Male');
    setEmail('');
    setAddress('');
    setEmergencyContact('');
    setDuplicateWarning(null);
    setIsRegisterOpen(true);
  };

  const handleOpenEdit = (p: Patient) => {
    if (!isSuperuser) return;
    setFullName(p.full_name);
    setPhone(p.phone || '');
    setAgeYears(p.age_years !== undefined && p.age_years !== null ? String(p.age_years) : '');
    setRawAgeInput(p.raw_age_input || '');
    setGender(p.gender);
    setEmail(p.email || '');
    setAddress(p.address || '');
    setEmergencyContact(p.emergency_contact || '');
    setIsEditOpen(true);
  };

  const handlePreSubmitRegister = (e: React.FormEvent) => {
    e.preventDefault();
    if (!fullName.trim()) return;

    // Perform duplicate check
    const dupCheck = store.checkDuplicatePatients(phone, fullName);
    if (dupCheck.exactMatch || dupCheck.ambiguousMatches.length > 0) {
      setDuplicateWarning(dupCheck);
      return;
    }

    // Direct commit if no match found
    executeRegistration();
  };

  const executeRegistration = async () => {
    if (isRegistering) return;
    setIsRegistering(true);
    try {
      const parsedAge = ageYears.trim() !== '' ? parseInt(ageYears, 10) : undefined;
      const newPat = await store.registerPatient({
        full_name: fullName.trim(),
        phone: phone.trim() || undefined,
        age_years: parsedAge,
        raw_age_input: rawAgeInput.trim() || undefined,
        gender,
        email: email.trim() || undefined,
        address: address.trim() || undefined,
        emergency_contact: emergencyContact.trim() || undefined,
      });

      setIsRegisterOpen(false);
      setDuplicateWarning(null);
      setSelectedPatient(newPat);
    } catch (err: unknown) {
      alert(err instanceof Error ? err.message : 'Registration failed.');
    } finally {
      setIsRegistering(false);
    }
  };

  const handleSaveEdit = (e: React.FormEvent) => {
    e.preventDefault();
    if (!selectedPatient || !isSuperuser) return;
    try {
      const parsedAge = ageYears.trim() !== '' ? parseInt(ageYears, 10) : undefined;
      const updated = store.updatePatient(selectedPatient.id, {
        full_name: fullName.trim(),
        phone: phone.trim() || undefined,
        age_years: parsedAge,
        raw_age_input: rawAgeInput.trim() || undefined,
        gender,
        email: email.trim() || undefined,
        address: address.trim() || undefined,
        emergency_contact: emergencyContact.trim() || undefined,
      });
      setSelectedPatient(updated);
      setIsEditOpen(false);
    } catch (err: unknown) {
      alert(err instanceof Error ? err.message : 'Update failed.');
    }
  };

  // Patient history
  const allVisits = store.getVisits();
  const patientVisits = selectedPatient
    ? allVisits.filter((v) => v.patient_id === selectedPatient.id)
    : [];

  return (
    <div style={{ padding: '1.5rem', maxWidth: '1400px', margin: '0 auto' }}>
      {/* Top Bar — Excluded from print */}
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
          <h2 style={{ fontSize: '1.5rem', fontWeight: 800 }}>Patient Registration & Records</h2>
          <p style={{ color: 'var(--text-secondary)', fontSize: '0.875rem' }}>
            Lookup permanent patient numbers, view comprehensive clinical visits, and register new patients.
          </p>
        </div>

        <button onClick={handleOpenRegister} className="btn btn-primary">
          <UserPlus size={16} />
          <span>Register New Patient</span>
        </button>
      </div>

      {/* Main Grid: Search/List on Left, Patient Record on Right — Excluded from print */}
      <div
        className={selectedPatient ? "grid-split-view no-print" : "no-print"}
        style={{
          display: 'grid',
          gridTemplateColumns: selectedPatient ? undefined : '1fr',
          gap: '1.25rem',
          alignItems: 'start',
        }}
      >
        {/* Patient Search & List Panel */}
        <div className="glass-panel" style={{ padding: '1.25rem' }}>
          <div style={{ position: 'relative', marginBottom: '1rem' }}>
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
              placeholder="Search by ID, name, or phone..."
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
              className="form-input"
              style={{ paddingLeft: '2.4rem' }}
            />
          </div>

          <div style={{ fontSize: '0.75rem', fontWeight: 700, color: 'var(--text-muted)', marginBottom: '0.65rem' }}>
            TOTAL PATIENTS REGISTERED: {patients.length}
          </div>

          <div style={{ display: 'flex', flexDirection: 'column', gap: '0.5rem', maxHeight: '680px', overflowY: 'auto' }}>
            {patients.length === 0 ? (
              <div style={{ textAlign: 'center', padding: '2rem 1rem', color: 'var(--text-muted)' }}>
                No patients found. Click "Register New Patient" to create a record.
              </div>
            ) : (
              patients.map((pat) => {
                const isSelected = selectedPatient?.id === pat.id;
                return (
                  <div
                    key={pat.id}
                    onClick={() => setSelectedPatient(pat)}
                    style={{
                      padding: '0.85rem 1rem',
                      borderRadius: 'var(--radius-md)',
                      background: isSelected ? 'var(--bg-elevated)' : 'var(--bg-input)',
                      border: isSelected ? '1px solid var(--cyan-accent)' : '1px solid var(--border-light)',
                      cursor: 'pointer',
                      transition: 'all 0.15s ease',
                    }}
                    onMouseEnter={(e) => {
                      if (!isSelected) e.currentTarget.style.borderColor = 'var(--border-medium)';
                    }}
                    onMouseLeave={(e) => {
                      if (!isSelected) e.currentTarget.style.borderColor = 'var(--border-light)';
                    }}
                  >
                    <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start' }}>
                      <span className="code-tag">{pat.patient_number}</span>
                      <span className="badge badge-neutral" style={{ fontSize: '0.7rem' }}>
                        {pat.gender} • {pat.age_years !== undefined && pat.age_years !== null ? `${pat.age_years} yrs` : (pat.raw_age_input || pat.age_category || 'Age N/A')}
                      </span>
                      {pat.manual_review_required && (
                        <span className="badge badge-warning" style={{ fontSize: '0.65rem', marginLeft: '0.25rem' }}>
                          Review
                        </span>
                      )}
                    </div>
                    <div style={{ fontWeight: 700, fontSize: '0.95rem', marginTop: '0.35rem' }}>
                      {pat.full_name}
                    </div>
                    {pat.phone && (
                      <div style={{ fontSize: '0.78rem', color: 'var(--text-secondary)', display: 'flex', alignItems: 'center', gap: '0.35rem', marginTop: '0.2rem' }}>
                        <Phone size={12} />
                        <span>{pat.phone}</span>
                      </div>
                    )}
                  </div>
                );
              })
            )}
          </div>
        </div>

        {/* Selected Patient Details & Clinical History Panel */}
        {selectedPatient && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '1.25rem' }}>
            {/* Mobile Return to Search Button */}
            <div className="mobile-only" style={{ marginBottom: '0.25rem' }}>
              <button
                type="button"
                onClick={() => {
                  setSelectedPatient(null);
                  if (onClearInitialSelectedPatient) onClearInitialSelectedPatient();
                }}
                className="btn btn-secondary btn-sm"
                style={{ display: 'flex', alignItems: 'center', gap: '0.35rem' }}
              >
                <span>← Back to Patients Search</span>
              </button>
            </div>

            {/* Demographics Card */}
            <div className="glass-panel" style={{ padding: '1.5rem' }}>
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', flexWrap: 'wrap', gap: '1rem' }}>
                <div>
                  <div style={{ display: 'flex', alignItems: 'center', gap: '0.75rem', marginBottom: '0.35rem' }}>
                    <span className="code-tag" style={{ fontSize: '1rem', padding: '0.25rem 0.6rem' }}>
                      {selectedPatient.patient_number}
                    </span>
                    <span className="badge badge-info">{selectedPatient.gender}</span>
                    {selectedPatient.age_years !== undefined && selectedPatient.age_years !== null ? (
                      <span className="badge badge-neutral">{selectedPatient.age_years} Years</span>
                    ) : selectedPatient.raw_age_input ? (
                      <span className="badge badge-neutral">{selectedPatient.raw_age_input}</span>
                    ) : selectedPatient.age_category ? (
                      <span className="badge badge-neutral">{selectedPatient.age_category}</span>
                    ) : (
                      <span className="badge badge-neutral">Age N/A</span>
                    )}
                    {selectedPatient.manual_review_required && (
                      <span className="badge badge-warning">Needs Age Review</span>
                    )}
                  </div>
                  <h3 style={{ fontSize: '1.45rem', fontWeight: 800 }}>{selectedPatient.full_name}</h3>
                  <div style={{ display: 'flex', gap: '1.5rem', marginTop: '0.5rem', fontSize: '0.85rem', color: 'var(--text-secondary)' }}>
                    {selectedPatient.phone && (
                      <span style={{ display: 'flex', alignItems: 'center', gap: '0.35rem' }}>
                        <Phone size={14} style={{ color: 'var(--emerald-accent)' }} />
                        {selectedPatient.phone}
                      </span>
                    )}
                    {selectedPatient.email && <span>{selectedPatient.email}</span>}
                    {selectedPatient.address && <span>{selectedPatient.address}</span>}
                  </div>
                </div>

                <div style={{ display: 'flex', gap: '0.6rem' }}>
                  {isSuperuser && (
                    <button onClick={() => handleOpenEdit(selectedPatient)} className="btn btn-secondary btn-sm">
                      <Edit2 size={14} />
                      <span>Edit Info</span>
                    </button>
                  )}
                  <button
                    onClick={() => onInitiateNewVisit && onInitiateNewVisit(selectedPatient)}
                    className="btn btn-primary btn-sm"
                  >
                    <PlusIcon size={14} />
                    <span>Create Visit / Order Test</span>
                  </button>
                </div>
              </div>
            </div>

            {/* Visit History Section */}
            <div className="glass-panel" style={{ padding: '1.25rem' }}>
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '1rem' }}>
                <h4 style={{ fontSize: '1.1rem', fontWeight: 700 }}>
                  Clinical Visits & Diagnostic History ({patientVisits.length})
                </h4>
              </div>

              {patientVisits.length === 0 ? (
                <div style={{ textAlign: 'center', padding: '2rem', color: 'var(--text-muted)' }}>
                  No previous visits recorded for this patient. Click "Create Visit / Order Test" to order investigations.
                </div>
              ) : (
                <div style={{ display: 'flex', flexDirection: 'column', gap: '0.85rem' }}>
                  {patientVisits.map((v) => (
                    <div
                      key={v.id}
                      style={{
                        padding: '1rem',
                        background: 'var(--bg-input)',
                        border: '1px solid var(--border-light)',
                        borderRadius: 'var(--radius-md)',
                      }}
                    >
                      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '0.5rem' }}>
                        <div style={{ display: 'flex', alignItems: 'center', gap: '0.65rem' }}>
                          <span className="code-tag">{v.visit_number}</span>
                          <span style={{ fontSize: '0.85rem', color: 'var(--text-secondary)', display: 'flex', alignItems: 'center', gap: '0.3rem' }}>
                            <Calendar size={13} /> {v.visit_date}
                          </span>
                        </div>
                        <span
                          className={`badge ${
                            v.balance_amount === 0 ? 'badge-success' : 'badge-warning'
                          }`}
                        >
                          {v.balance_amount === 0 ? 'Fully Paid' : `Balance: ${formatCurrency(v.balance_amount, settings.currency_symbol)}`}
                        </span>
                      </div>

                      {/* Tests in this visit */}
                      <div style={{ marginTop: '0.5rem' }}>
                        <div style={{ fontSize: '0.75rem', fontWeight: 700, color: 'var(--text-muted)', marginBottom: '0.3rem' }}>
                          ORDERED INVESTIGATIONS:
                        </div>
                        <div style={{ display: 'flex', flexWrap: 'wrap', gap: '0.4rem' }}>
                          {v.ordered_tests?.map((ot) => (
                            <span
                              key={ot.id}
                              style={{
                                padding: '0.2rem 0.6rem',
                                background: 'var(--bg-elevated)',
                                border: '1px solid var(--border-light)',
                                borderRadius: 'var(--radius-sm)',
                                fontSize: '0.78rem',
                              }}
                            >
                              <strong>{ot.test_name}</strong> ({formatCurrency(ot.price_snapshot, settings.currency_symbol)})
                            </span>
                          ))}
                        </div>
                      </div>

                      {/* Financial breakdown */}
                      <div
                        style={{
                          display: 'flex',
                          justifyContent: 'space-between',
                          alignItems: 'center',
                          marginTop: '0.75rem',
                          paddingTop: '0.5rem',
                          borderTop: '1px solid var(--border-light)',
                          fontSize: '0.85rem',
                        }}
                      >
                        <div>
                          Total: <strong>{formatCurrency(v.total_amount, settings.currency_symbol)}</strong> | Paid: <strong>{formatCurrency(v.paid_amount, settings.currency_symbol)}</strong>
                        </div>
                        <div style={{ display: 'flex', gap: '0.4rem', flexWrap: 'wrap' }}>
                          <button
                            type="button"
                            onClick={() => setSelectedVisitForReport(v)}
                            className="btn btn-secondary btn-sm"
                            style={{ padding: '0.25rem 0.65rem' }}
                            title="Print Laboratory Diagnostic Report"
                          >
                            <Printer size={13} />
                            <span>Print Report</span>
                          </button>
                          {onSelectVisitForDetails && (
                            <button
                              onClick={() => onSelectVisitForDetails(v.id)}
                              className="btn btn-secondary btn-sm"
                              style={{ padding: '0.25rem 0.65rem' }}
                            >
                              <span>Open Visit Details</span>
                              <ChevronRight size={13} />
                            </button>
                          )}
                        </div>
                      </div>
                    </div>
                  ))}
                </div>
              )}
            </div>
          </div>
        )}
      </div>

      {/* Register New Patient Modal */}
      {isRegisterOpen && (
        <div className="modal-overlay" onClick={() => setIsRegisterOpen(false)}>
          <div className="modal-content" onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3 style={{ fontSize: '1.15rem', fontWeight: 700 }}>Register New Patient</h3>
              <button onClick={() => setIsRegisterOpen(false)} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>
            <form onSubmit={handlePreSubmitRegister}>
              <div className="modal-body">
                <div style={{ padding: '0.65rem 0.85rem', background: 'var(--cyan-subtle)', border: '1px solid rgba(6, 182, 212, 0.3)', borderRadius: 'var(--radius-md)', fontSize: '0.8rem', color: 'var(--cyan-accent)', marginBottom: '1rem' }}>
                  A permanent, unique patient number ({settings.patient_number_prefix}-YYYY-XXXX) will be automatically generated by the database upon saving.
                </div>

                <div className="form-group">
                  <label className="form-label">Full Name *</label>
                  <input
                    type="text"
                    required
                    autoFocus
                    placeholder="e.g. Amina Mohammed"
                    value={fullName}
                    onChange={(e) => setFullName(e.target.value)}
                    className="form-input"
                  />
                </div>

                <div className="grid-responsive-2">
                  <div className="form-group">
                    <label className="form-label">Phone Number</label>
                    <input
                      type="tel"
                      placeholder="e.g. +234 803 123 4567"
                      value={phone}
                      onChange={(e) => setPhone(e.target.value)}
                      className="form-input"
                    />
                  </div>
                  <div className="form-group">
                    <label className="form-label">Age in Years (Optional)</label>
                    <input
                      type="number"
                      min="0"
                      max="150"
                      placeholder="e.g. 25"
                      value={ageYears}
                      onChange={(e) => setAgeYears(e.target.value)}
                      className="form-input"
                    />
                  </div>
                </div>

                <div className="grid-responsive-2">
                  <div className="form-group">
                    <label className="form-label">Gender *</label>
                    <select
                      value={gender}
                      onChange={(e) => setGender(e.target.value as GenderType)}
                      className="form-select"
                    >
                      <option value="Male">Male</option>
                      <option value="Female">Female</option>
                      <option value="Other">Other</option>
                      <option value="Unknown">Unknown</option>
                    </select>
                  </div>
                  <div className="form-group">
                    <label className="form-label">Email Address</label>
                    <input
                      type="email"
                      placeholder="e.g. patient@gmail.com"
                      value={email}
                      onChange={(e) => setEmail(e.target.value)}
                      className="form-input"
                    />
                  </div>
                </div>

                <div className="form-group">
                  <label className="form-label">Residential Address</label>
                  <input
                    type="text"
                    placeholder="e.g. 14 Bama Road, Maiduguri / Monguno"
                    value={address}
                    onChange={(e) => setAddress(e.target.value)}
                    className="form-input"
                  />
                </div>

                <div className="form-group">
                  <label className="form-label">Emergency Contact / Next of Kin</label>
                  <input
                    type="text"
                    placeholder="e.g. Brother: Ali (+234 802 000 0000)"
                    value={emergencyContact}
                    onChange={(e) => setEmergencyContact(e.target.value)}
                    className="form-input"
                  />
                </div>
              </div>
              <div className="modal-footer">
                <button type="button" onClick={() => setIsRegisterOpen(false)} className="btn btn-secondary">
                  Cancel
                </button>
                <button type="submit" className="btn btn-primary">
                  Check & Register Patient
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Duplicate / Ambiguous Match Resolution Modal */}
      {duplicateWarning && (
        <div className="modal-overlay" onClick={() => setDuplicateWarning(null)}>
          <div className="modal-content" style={{ maxWidth: '580px' }} onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <div style={{ display: 'flex', alignItems: 'center', gap: '0.6rem' }}>
                <AlertCircle size={20} style={{ color: 'var(--amber-warning)' }} />
                <h3 style={{ fontSize: '1.1rem', fontWeight: 700 }}>Existing Patient Match Found</h3>
              </div>
              <button onClick={() => setDuplicateWarning(null)} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>
            <div className="modal-body">
              <p style={{ fontSize: '0.875rem', color: 'var(--text-secondary)', marginBottom: '1rem' }}>
                The system detected possible existing patient records matching the phone number or name you entered. To prevent duplicate patient numbers, review the candidates below:
              </p>

              {duplicateWarning.exactMatch && (
                <div style={{ padding: '0.85rem', background: 'var(--rose-subtle)', border: '1px solid rgba(244, 63, 94, 0.4)', borderRadius: 'var(--radius-md)', marginBottom: '1rem' }}>
                  <div style={{ fontSize: '0.75rem', fontWeight: 700, color: 'var(--rose-danger)', textTransform: 'uppercase' }}>
                    EXACT MATCH CANDIDATE
                  </div>
                  <div style={{ fontSize: '1rem', fontWeight: 700, marginTop: '0.2rem' }}>
                    {duplicateWarning.exactMatch.full_name} ({duplicateWarning.exactMatch.patient_number})
                  </div>
                  <div style={{ fontSize: '0.8rem', color: 'var(--text-secondary)' }}>
                    Phone: {duplicateWarning.exactMatch.phone} • {duplicateWarning.exactMatch.gender} • {duplicateWarning.exactMatch.age_years || 'N/A'} yrs
                  </div>
                  <button
                    onClick={() => {
                      setSelectedPatient(duplicateWarning.exactMatch!);
                      setDuplicateWarning(null);
                      setIsRegisterOpen(false);
                    }}
                    className="btn btn-primary btn-sm"
                    style={{ marginTop: '0.65rem' }}
                  >
                    Reuse Existing Patient Record
                  </button>
                </div>
              )}

              {duplicateWarning.ambiguousMatches.length > 0 && (
                <div>
                  <div style={{ fontSize: '0.78rem', fontWeight: 700, color: 'var(--text-muted)', marginBottom: '0.5rem' }}>
                    SIMILAR / CANDIDATE RECORDS:
                  </div>
                  <div style={{ display: 'flex', flexDirection: 'column', gap: '0.5rem' }}>
                    {duplicateWarning.ambiguousMatches.map((cand) => (
                      <div
                        key={cand.id}
                        style={{
                          padding: '0.65rem 0.85rem',
                          background: 'var(--bg-input)',
                          border: '1px solid var(--border-light)',
                          borderRadius: 'var(--radius-sm)',
                          display: 'flex',
                          justifyContent: 'space-between',
                          alignItems: 'center',
                        }}
                      >
                        <div>
                          <div style={{ fontWeight: 600 }}>{cand.full_name}</div>
                          <div style={{ fontSize: '0.75rem', color: 'var(--text-secondary)' }}>
                            {cand.patient_number} • Phone: {cand.phone || 'None'}
                          </div>
                        </div>
                        <button
                          onClick={() => {
                            setSelectedPatient(cand);
                            setDuplicateWarning(null);
                            setIsRegisterOpen(false);
                          }}
                          className="btn btn-secondary btn-sm"
                        >
                          Select This Patient
                        </button>
                      </div>
                    ))}
                  </div>
                </div>
              )}
            </div>
            <div className="modal-footer" style={{ justifyContent: 'space-between' }}>
              <button onClick={() => setDuplicateWarning(null)} className="btn btn-secondary">
                Back to Edit
              </button>
              <button
                onClick={executeRegistration}
                className="btn btn-danger"
                disabled={isRegistering}
                title="Only if this is confirmed to be a completely different individual"
              >
                {isRegistering ? 'Registering...' : 'No Match: Create New Patient Anyway'}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Edit Demographic Details Modal */}
      {isEditOpen && isSuperuser && selectedPatient && (
        <div className="modal-overlay" onClick={() => setIsEditOpen(false)}>
          <div className="modal-content" onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3 style={{ fontSize: '1.15rem', fontWeight: 700 }}>
                Update Demographics — {selectedPatient.patient_number}
              </h3>
              <button onClick={() => setIsEditOpen(false)} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>
            <form onSubmit={handleSaveEdit}>
              <div className="modal-body">
                <p style={{ fontSize: '0.8rem', color: 'var(--text-muted)', marginBottom: '1rem' }}>
                  Permanent Patient Number is immutable to preserve historical integrity.
                </p>

                <div className="form-group">
                  <label className="form-label">Full Name *</label>
                  <input
                    type="text"
                    required
                    value={fullName}
                    onChange={(e) => setFullName(e.target.value)}
                    className="form-input"
                  />
                </div>

                <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '1rem' }}>
                  <div className="form-group">
                    <label className="form-label">Phone Number</label>
                    <input
                      type="tel"
                      value={phone}
                      onChange={(e) => setPhone(e.target.value)}
                      className="form-input"
                    />
                  </div>
                  <div className="form-group">
                    <label className="form-label">Age in Years (Optional)</label>
                    <input
                      type="number"
                      min="0"
                      max="150"
                      placeholder="e.g. 25"
                      value={ageYears}
                      onChange={(e) => setAgeYears(e.target.value)}
                      className="form-input"
                    />
                  </div>
                </div>

                <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '1rem' }}>
                  <div className="form-group">
                    <label className="form-label">Gender</label>
                    <select
                      value={gender}
                      onChange={(e) => setGender(e.target.value as GenderType)}
                      className="form-select"
                    >
                      <option value="Male">Male</option>
                      <option value="Female">Female</option>
                      <option value="Other">Other</option>
                      <option value="Unknown">Unknown</option>
                    </select>
                  </div>
                  <div className="form-group">
                    <label className="form-label">Email Address</label>
                    <input
                      type="email"
                      value={email}
                      onChange={(e) => setEmail(e.target.value)}
                      className="form-input"
                    />
                  </div>
                </div>

                <div className="form-group">
                  <label className="form-label">Residential Address</label>
                  <input
                    type="text"
                    value={address}
                    onChange={(e) => setAddress(e.target.value)}
                    className="form-input"
                  />
                </div>

                <div className="form-group">
                  <label className="form-label">Emergency Contact</label>
                  <input
                    type="text"
                    value={emergencyContact}
                    onChange={(e) => setEmergencyContact(e.target.value)}
                    className="form-input"
                  />
                </div>
              </div>
              <div className="modal-footer">
                <button type="button" onClick={() => setIsEditOpen(false)} className="btn btn-secondary">
                  Cancel
                </button>
                <button type="submit" className="btn btn-primary">
                  Save Changes
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Universal Printable Diagnostic Laboratory Report */}
      {selectedVisitForReport && (
        <DiagnosticReportModal
          visit={selectedVisitForReport}
          onClose={() => setSelectedVisitForReport(null)}
        />
      )}
    </div>
  );
};

const PlusIcon: React.FC<{ size?: number }> = ({ size = 16 }) => (
  <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.5" strokeLinecap="round" strokeLinejoin="round">
    <line x1="12" y1="5" x2="12" y2="19" />
    <line x1="5" y1="12" x2="19" y2="12" />
  </svg>
);
