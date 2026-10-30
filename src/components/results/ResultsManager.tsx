import React, { useState } from 'react';
import {
  Search,
  CheckCircle2,
  Printer,
  Edit,
  History,
  AlertCircle,
  FileCheck,
  X,
  UserCheck,
  Send,
} from 'lucide-react';
import { store } from '../../lib/store';
import type { OrderedTest, PatientVisit, TestResult } from '../../types';

interface ResultsManagerProps {
  initialOrderedTestId?: string | null;
  onClearInitialOrder?: () => void;
}

export const ResultsManager: React.FC<ResultsManagerProps> = ({
  initialOrderedTestId,
  onClearInitialOrder,
}) => {
  const currentStaff = store.getCurrentStaff();
  const settings = store.getSettings();

  const [searchQuery, setSearchQuery] = useState('');
  const [statusFilter, setStatusFilter] = useState<string>('all');

  // Result Entry / Edit Modal
  const [activeOrderForEntry, setActiveOrderForEntry] = useState<OrderedTest | null>(null);
  const [resultValue, setResultValue] = useState('');
  const [refRangeUsed, setRefRangeUsed] = useState('');
  const [unit, setUnit] = useState('');
  const [clinicalNotes, setClinicalNotes] = useState('');
  const [entryError, setEntryError] = useState<string | null>(null);

  // Result Approval & Release Modal
  const [reviewResult, setReviewResult] = useState<TestResult | null>(null);

  // Amendment Modal
  const [amendResult, setAmendResult] = useState<TestResult | null>(null);
  const [amendedValue, setAmendedValue] = useState('');
  const [amendmentReason, setAmendmentReason] = useState('');

  // Printable Report Modal
  const [reportVisit, setReportVisit] = useState<PatientVisit | null>(null);

  const visits = store.getVisits();
  const allResults = store.getTestResults();

  // Find all ordered tests across visits
  const allOrderedTests: Array<OrderedTest & { visit?: PatientVisit; result?: TestResult }> = [];
  for (const v of visits) {
    for (const ot of v.ordered_tests || []) {
      const res = allResults.find((r) => r.ordered_test_id === ot.id);
      allOrderedTests.push({
        ...ot,
        visit: v,
        result: res,
      });
    }
  }

  const handleOpenResultEntry = React.useCallback((order: OrderedTest) => {
    setActiveOrderForEntry(order);
    const existing = store.getResultForOrderedTest(order.id);
    const testDef = store.getLabTests(true).find((t) => t.id === order.test_id);

    if (existing) {
      setResultValue(existing.result_value || '');
      setRefRangeUsed(existing.reference_range_used || testDef?.reference_range || '');
      setUnit(existing.unit || testDef?.unit || '');
      setClinicalNotes(existing.clinical_notes || '');
    } else {
      setResultValue('');
      setRefRangeUsed(testDef?.reference_range || '');
      setUnit(testDef?.unit || '');
      setClinicalNotes('');
    }
    setEntryError(null);
  }, []);

  // Handle incoming prop from other view
  React.useEffect(() => {
    if (initialOrderedTestId) {
      const target = allOrderedTests.find((o) => o.id === initialOrderedTestId);
      if (target) {
        handleOpenResultEntry(target);
      }
    }
  }, [initialOrderedTestId, handleOpenResultEntry]);

  const filteredOrders = allOrderedTests.filter((item) => {
    const matchesSearch =
      item.test_name.toLowerCase().includes(searchQuery.toLowerCase()) ||
      item.test_code.toLowerCase().includes(searchQuery.toLowerCase()) ||
      item.visit?.patient?.full_name.toLowerCase().includes(searchQuery.toLowerCase()) ||
      item.visit?.patient?.patient_number.toLowerCase().includes(searchQuery.toLowerCase());
    const resultStatus = item.result?.status || 'pending';
    const matchesStatus = statusFilter === 'all' || resultStatus === statusFilter;
    return matchesSearch && matchesStatus;
  });

  const handleSaveResult = (submitForReview: boolean) => {
    if (!activeOrderForEntry) return;
    setEntryError(null);

    try {
      store.saveTestResult(
        activeOrderForEntry.id,
        resultValue,
        refRangeUsed.trim() || undefined,
        unit.trim() || undefined,
        clinicalNotes.trim() || undefined,
        submitForReview
      );
      setActiveOrderForEntry(null);
      if (onClearInitialOrder) onClearInitialOrder();
    } catch (err: unknown) {
      setEntryError(err instanceof Error ? err.message : 'Failed to save test result.');
    }
  };

  const handleApproveReleaseAction = (action: 'approve' | 'release' | 'reject') => {
    if (!reviewResult) return;
    try {
      store.approveAndReleaseResult(reviewResult.id, action);
      setReviewResult(null);
    } catch (err: unknown) {
      alert(err instanceof Error ? err.message : 'Action failed.');
    }
  };

  const handleCommitAmendment = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!amendResult) return;
    if (!amendmentReason.trim()) {
      alert('Mandatory reason for amendment must be specified.');
      return;
    }
    try {
      await store.amendReleasedResult(amendResult.id, amendedValue, amendmentReason.trim());
      setAmendResult(null);
    } catch (err: unknown) {
      alert(err instanceof Error ? err.message : 'Amendment failed.');
    }
  };

  const handleOpenReport = (visit: PatientVisit) => {
    setReportVisit(visit);
  };

  return (
    <div style={{ padding: '1.5rem', maxWidth: '1400px', margin: '0 auto' }}>
      {/* Top Header */}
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
          <h2 style={{ fontSize: '1.5rem', fontWeight: 800 }}>Laboratory Results & Clinical Reports</h2>
          <p style={{ color: 'var(--text-secondary)', fontSize: '0.875rem' }}>
            Specimen results entry, reviewer approval workflow, revision tracking, and diagnostic release.
          </p>
        </div>
      </div>

      {/* Filter Row */}
      <div
        className="glass-panel"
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
        <div style={{ position: 'relative', width: '320px' }}>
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
            placeholder="Search test name, code, patient..."
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            className="form-input"
            style={{ paddingLeft: '2.4rem' }}
          />
        </div>

        <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
          <span style={{ fontSize: '0.8rem', color: 'var(--text-secondary)', fontWeight: 600 }}>Result Status:</span>
          <select
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value)}
            className="form-select"
            style={{ width: '180px' }}
          >
            <option value="all">All Statuses</option>
            <option value="draft">Drafts</option>
            <option value="submitted_for_review">Submitted for Review</option>
            <option value="approved">Approved (Pending Release)</option>
            <option value="released">Released / Final</option>
          </select>
        </div>
      </div>

      {/* Ordered Tests & Results Table */}
      <div className="glass-panel" style={{ overflow: 'hidden' }}>
        <div className="table-responsive">
          <table className="data-table">
            <thead>
              <tr>
                <th>Test / Code</th>
                <th>Patient Details</th>
                <th>Visit ID</th>
                <th>Result Finding</th>
                <th>Status</th>
                <th>Performed By</th>
                <th>Actions</th>
              </tr>
            </thead>
            <tbody>
              {filteredOrders.length === 0 ? (
                <tr>
                  <td colSpan={7} style={{ textAlign: 'center', padding: '2.5rem', color: 'var(--text-muted)' }}>
                    No ordered tests found. Orders appear here once created through Patient Visits.
                  </td>
                </tr>
              ) : (
                filteredOrders.map((item) => {
                  const res = item.result;
                  const canEnter = currentStaff?.can_enter_results || currentStaff?.role === 'superuser';
                  const canReview = currentStaff?.can_review_results || currentStaff?.role === 'superuser';

                  return (
                    <tr key={item.id}>
                      <td>
                        <div style={{ fontWeight: 700 }}>{item.test_name}</div>
                        <span className="code-tag">{item.test_code}</span>
                      </td>
                      <td>
                        <div style={{ fontWeight: 600 }}>{item.visit?.patient?.full_name}</div>
                        <span className="code-tag" style={{ fontSize: '0.72rem' }}>
                          {item.visit?.patient?.patient_number}
                        </span>
                      </td>
                      <td>
                        <span className="code-tag">{item.visit?.visit_number}</span>
                      </td>
                      <td>
                        {res?.result_value ? (
                          <div>
                            <span style={{ fontWeight: 700, fontSize: '0.95rem' }}>{res.result_value}</span>
                            {res.unit && <span style={{ color: 'var(--text-muted)', fontSize: '0.8rem' }}> {res.unit}</span>}
                            {res.reference_range_used && (
                              <div style={{ fontSize: '0.72rem', color: 'var(--text-secondary)' }}>
                                Ref: {res.reference_range_used}
                              </div>
                            )}
                          </div>
                        ) : (
                          <span style={{ color: 'var(--text-muted)' }}>Pending analysis</span>
                        )}
                      </td>
                      <td>
                        <span
                          className={`badge ${
                            res?.status === 'released'
                              ? 'badge-success'
                              : res?.status === 'approved'
                              ? 'badge-info'
                              : res?.status === 'submitted_for_review'
                              ? 'badge-warning'
                              : 'badge-neutral'
                          }`}
                        >
                          {res?.status || 'Not Started'}
                        </span>
                      </td>
                      <td style={{ fontSize: '0.8rem' }}>{res?.performer_name || '—'}</td>
                      <td>
                        <div style={{ display: 'flex', gap: '0.4rem', flexWrap: 'wrap' }}>
                          {/* Enter Result / Edit Draft */}
                          {(!res || res.status === 'draft') && canEnter && (
                            <button
                              onClick={() => handleOpenResultEntry(item)}
                              className="btn btn-primary btn-sm"
                            >
                              <Edit size={13} />
                              <span>{res ? 'Edit Draft' : 'Enter Result'}</span>
                            </button>
                          )}

                          {/* Review & Approve Button */}
                          {res?.status === 'submitted_for_review' && canReview && (
                            <button
                              onClick={() => setReviewResult(res)}
                              className="btn btn-cyan btn-sm"
                            >
                              <UserCheck size={13} />
                              <span>Review & Approve</span>
                            </button>
                          )}

                          {/* Release Button */}
                          {res?.status === 'approved' && canReview && (
                            <button
                              onClick={() => setReviewResult(res)}
                              className="btn btn-primary btn-sm"
                            >
                              <FileCheck size={13} />
                              <span>Release Report</span>
                            </button>
                          )}

                          {/* View / Print Report for Visit */}
                          {res?.status === 'released' && item.visit && (
                            <button
                              onClick={() => handleOpenReport(item.visit!)}
                              className="btn btn-secondary btn-sm"
                              title="Print Laboratory Diagnostic Report"
                            >
                              <Printer size={13} />
                              <span>Report</span>
                            </button>
                          )}

                          {/* Amendment for Released Result */}
                          {res?.status === 'released' && canReview && (
                            <button
                              onClick={() => {
                                setAmendResult(res);
                                setAmendedValue(res.result_value || '');
                                setAmendmentReason('');
                              }}
                              className="btn btn-secondary btn-sm"
                              title="Amend Released Result with Audit"
                            >
                              <History size={13} />
                              <span>Amend</span>
                            </button>
                          )}
                        </div>
                      </td>
                    </tr>
                  );
                })
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Result Entry / Edit Draft Modal */}
      {activeOrderForEntry && (
        <div className="modal-overlay" onClick={() => setActiveOrderForEntry(null)}>
          <div className="modal-content" style={{ maxWidth: '520px' }} onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3 style={{ fontSize: '1.1rem', fontWeight: 700 }}>
                Record Test Result — {activeOrderForEntry.test_name}
              </h3>
              <button onClick={() => setActiveOrderForEntry(null)} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>
            <div className="modal-body">
              {entryError && (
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
                  {entryError}
                </div>
              )}

              <div className="form-group">
                <label className="form-label">Result Finding / Measured Value *</label>
                <input
                  type="text"
                  required
                  autoFocus
                  placeholder="e.g. 1+ (Trophozoites seen), 12.5, Reactive, Negative"
                  value={resultValue}
                  onChange={(e) => setResultValue(e.target.value)}
                  className="form-input"
                  style={{ fontSize: '1.1rem', fontWeight: 700 }}
                />
              </div>

              <div className="grid-responsive-2">
                <div className="form-group">
                  <label className="form-label">Clinical Reference Range</label>
                  <input
                    type="text"
                    placeholder="e.g. 4.0 - 11.0, Negative"
                    value={refRangeUsed}
                    onChange={(e) => setRefRangeUsed(e.target.value)}
                    className="form-input"
                  />
                </div>
                <div className="form-group">
                  <label className="form-label">Unit</label>
                  <input
                    type="text"
                    placeholder="e.g. g/dL, %"
                    value={unit}
                    onChange={(e) => setUnit(e.target.value)}
                    className="form-input"
                  />
                </div>
              </div>

              <div className="form-group">
                <label className="form-label">Clinical Observations & Comments</label>
                <textarea
                  rows={3}
                  placeholder="e.g. Specimen adequately clotted; repeat recommended in 48 hours if fever persists..."
                  value={clinicalNotes}
                  onChange={(e) => setClinicalNotes(e.target.value)}
                  className="form-textarea"
                />
              </div>
            </div>
            <div className="modal-footer" style={{ justifyContent: 'space-between' }}>
              <button
                type="button"
                onClick={() => handleSaveResult(false)}
                className="btn btn-secondary"
              >
                Save as Draft
              </button>
              <button
                type="button"
                onClick={() => handleSaveResult(true)}
                className="btn btn-primary"
              >
                <Send size={14} />
                <span>Submit for Supervisor Review</span>
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Reviewer Approval & Release Modal */}
      {reviewResult && (
        <div className="modal-overlay" onClick={() => setReviewResult(null)}>
          <div className="modal-content" style={{ maxWidth: '480px' }} onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3 style={{ fontSize: '1.1rem', fontWeight: 700 }}>Reviewer Result Verification</h3>
              <button onClick={() => setReviewResult(null)} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>
            <div className="modal-body">
              <p style={{ fontSize: '0.85rem', color: 'var(--text-secondary)', marginBottom: '1rem' }}>
                Verify clinical validity before authorizing release to patient.
              </p>

              <div style={{ background: 'var(--bg-input)', padding: '1rem', borderRadius: 'var(--radius-md)', marginBottom: '1.25rem' }}>
                <div style={{ fontSize: '0.75rem', color: 'var(--text-muted)' }}>ENTERED RESULT VALUE:</div>
                <div style={{ fontSize: '1.4rem', fontWeight: 800, marginTop: '0.2rem' }}>
                  {reviewResult.result_value} {reviewResult.unit}
                </div>
                {reviewResult.reference_range_used && (
                  <div style={{ fontSize: '0.8rem', color: 'var(--text-secondary)', marginTop: '0.2rem' }}>
                    Reference Range: {reviewResult.reference_range_used}
                  </div>
                )}
                {reviewResult.clinical_notes && (
                  <div style={{ fontSize: '0.8rem', marginTop: '0.5rem', fontStyle: 'italic' }}>
                    Notes: {reviewResult.clinical_notes}
                  </div>
                )}
              </div>

              <div className="grid-responsive-2">
                {reviewResult.status === 'submitted_for_review' && (
                  <button
                    onClick={() => handleApproveReleaseAction('approve')}
                    className="btn btn-cyan"
                  >
                    <CheckCircle2 size={16} />
                    <span>Approve Result</span>
                  </button>
                )}
                <button
                  onClick={() => handleApproveReleaseAction('release')}
                  className="btn btn-primary"
                >
                  <FileCheck size={16} />
                  <span>Authorize & Release</span>
                </button>
                <button
                  onClick={() => handleApproveReleaseAction('reject')}
                  className="btn btn-danger"
                >
                  <AlertCircle size={16} />
                  <span>Reject for Re-test</span>
                </button>
              </div>
            </div>
            <div className="modal-footer">
              <button onClick={() => setReviewResult(null)} className="btn btn-secondary">
                Cancel
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Amendment Modal for Released Results */}
      {amendResult && (
        <div className="modal-overlay" onClick={() => setAmendResult(null)}>
          <div className="modal-content" style={{ maxWidth: '480px' }} onClick={(e) => e.stopPropagation()}>
            <div className="modal-header">
              <h3 style={{ fontSize: '1.1rem', fontWeight: 700 }}>Amend Released Test Result</h3>
              <button onClick={() => setAmendResult(null)} className="btn btn-secondary btn-sm">
                <X size={15} />
              </button>
            </div>
            <form onSubmit={handleCommitAmendment}>
              <div className="modal-body">
                <p style={{ fontSize: '0.85rem', color: 'var(--text-secondary)', marginBottom: '1rem' }}>
                  Released results are legally protected clinical records. Amendments will be recorded with revision
                  numbers and reasons in the immutable revision log.
                </p>

                <div className="form-group">
                  <label className="form-label">Previous Released Result</label>
                  <input
                    type="text"
                    disabled
                    value={amendResult.result_value || ''}
                    className="form-input"
                    style={{ background: 'var(--bg-elevated)', opacity: 0.8 }}
                  />
                </div>

                <div className="form-group">
                  <label className="form-label">Amended / Corrected Result Value *</label>
                  <input
                    type="text"
                    required
                    autoFocus
                    value={amendedValue}
                    onChange={(e) => setAmendedValue(e.target.value)}
                    className="form-input"
                  />
                </div>

                <div className="form-group">
                  <label className="form-label">Mandatory Amendment Reason *</label>
                  <textarea
                    required
                    rows={3}
                    placeholder="e.g. Re-checked on automated analyzer; initial slide recount confirmed..."
                    value={amendmentReason}
                    onChange={(e) => setAmendmentReason(e.target.value)}
                    className="form-textarea"
                  />
                </div>
              </div>
              <div className="modal-footer">
                <button type="button" onClick={() => setAmendResult(null)} className="btn btn-secondary">
                  Cancel
                </button>
                <button type="submit" className="btn btn-primary">
                  Commit Amendment & Log
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Printable Diagnostic Laboratory Report */}
      {reportVisit && (
        <div className="modal-overlay" onClick={() => setReportVisit(null)}>
          <div
            className="modal-content"
            style={{ maxWidth: '800px', background: '#fff', color: '#000' }}
            onClick={(e) => e.stopPropagation()}
          >
            <div className="modal-header no-print" style={{ borderBottomColor: '#e2e8f0' }}>
              <h3 style={{ fontSize: '1rem', fontWeight: 700, color: '#000' }}>
                Diagnostic Laboratory Report — {reportVisit.visit_number}
              </h3>
              <button
                onClick={() => setReportVisit(null)}
                className="btn btn-secondary btn-sm"
                style={{ color: '#000', borderColor: '#cbd5e1' }}
              >
                <X size={15} />
              </button>
            </div>

            <div className="modal-body printable-document" style={{ padding: '2rem', fontFamily: 'var(--font-sans)', color: '#000' }}>
              {/* Lab Header */}
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', borderBottom: '3px solid #0f172a', paddingBottom: '1rem', marginBottom: '1.25rem' }}>
                <div>
                  <h1 style={{ fontSize: '1.45rem', fontWeight: 900, textTransform: 'uppercase', letterSpacing: '-0.01em', margin: 0, color: '#0f172a' }}>
                    {settings.lab_name}
                  </h1>
                  <div style={{ fontSize: '0.85rem', fontWeight: 600, color: '#334155' }}>
                    {settings.lab_tagline}
                  </div>
                  <div style={{ fontSize: '0.78rem', color: '#64748b', marginTop: '0.25rem' }}>
                    {settings.lab_address} • Tel: {settings.lab_phone} • {settings.lab_email}
                  </div>
                </div>
                <div style={{ textAlign: 'right' }}>
                  <div style={{ fontSize: '0.8rem', fontWeight: 700, color: '#0f172a', textTransform: 'uppercase', letterSpacing: '0.05em' }}>
                    CLINICAL DIAGNOSTIC REPORT
                  </div>
                  <div style={{ fontSize: '0.78rem', color: '#475569' }}>
                    Report Date: {reportVisit?.created_at ? new Date(reportVisit.created_at).toLocaleDateString() : '—'}
                  </div>
                </div>
              </div>

              {/* Patient Demographics */}
              <div
                style={{
                  display: 'grid',
                  gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 220px), 1fr))',
                  gap: '1rem',
                  background: '#f8fafc',
                  border: '1px solid #e2e8f0',
                  padding: '1rem',
                  borderRadius: '6px',
                  fontSize: '0.85rem',
                  marginBottom: '1.5rem',
                }}
              >
                <div>
                  <div><strong>Patient Name:</strong> {reportVisit.patient?.full_name}</div>
                  <div><strong>Permanent Patient ID:</strong> {reportVisit.patient?.patient_number}</div>
                  <div><strong>Gender / Age:</strong> {reportVisit.patient?.gender} / {reportVisit.patient?.age_years ? `${reportVisit.patient?.age_years} yrs` : 'N/A'}</div>
                </div>
                <div>
                  <div><strong>Visit Reference:</strong> {reportVisit.visit_number}</div>
                  <div><strong>Visit Date:</strong> {reportVisit.visit_date}</div>
                  <div><strong>Referring Doctor / Notes:</strong> {reportVisit.notes || 'Routine Clinical'}</div>
                </div>
              </div>

              {/* Diagnostic Results Table */}
              <div className="table-responsive">
                <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '0.9rem', marginBottom: '1rem' }}>
                <thead>
                  <tr style={{ borderBottom: '2px solid #0f172a', textAlign: 'left', background: '#f1f5f9' }}>
                    <th style={{ padding: '0.65rem' }}>Investigation / Parameter</th>
                    <th style={{ padding: '0.65rem' }}>Result Finding</th>
                    <th style={{ padding: '0.65rem' }}>Reference Range</th>
                    <th style={{ padding: '0.65rem' }}>Unit</th>
                    <th style={{ padding: '0.65rem' }}>Status</th>
                  </tr>
                </thead>
                <tbody>
                  {reportVisit.ordered_tests?.map((ot) => {
                    const r = allResults.find((res) => res.ordered_test_id === ot.id);
                    return (
                      <tr key={ot.id} style={{ borderBottom: '1px solid #e2e8f0' }}>
                        <td style={{ padding: '0.65rem', fontWeight: 600 }}>{ot.test_name}</td>
                        <td style={{ padding: '0.65rem', fontWeight: 800 }}>{r?.result_value || 'Pending'}</td>
                        <td style={{ padding: '0.65rem', color: '#475569' }}>{r?.reference_range_used || '—'}</td>
                        <td style={{ padding: '0.65rem', color: '#475569' }}>{r?.unit || '—'}</td>
                        <td style={{ padding: '0.65rem', textTransform: 'capitalize' }}>{r?.status || 'Pending'}</td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
              </div>

              {/* Signatures & Release Stamp */}
              <div style={{ display: 'flex', justifyContent: 'space-between', flexWrap: 'wrap', gap: '1.5rem', marginTop: '2rem', paddingTop: '1.5rem', borderTop: '1px solid #cbd5e1' }}>
                <div style={{ textAlign: 'center', width: '220px', maxWidth: '100%', flex: '1 1 180px' }}>
                  <div style={{ height: '35px' }}></div>
                  <div style={{ borderTop: '1px solid #000', paddingTop: '0.35rem', fontSize: '0.8rem', fontWeight: 600 }}>
                    Medical Laboratory Scientist
                  </div>
                  <div style={{ fontSize: '0.72rem', color: '#64748b' }}>Analyzed & Performed</div>
                </div>

                <div style={{ textAlign: 'center', width: '220px', maxWidth: '100%', flex: '1 1 180px' }}>
                  <div style={{ height: '35px' }}></div>
                  <div style={{ borderTop: '1px solid #000', paddingTop: '0.35rem', fontSize: '0.8rem', fontWeight: 600 }}>
                    Laboratory Director / Pathologist
                  </div>
                  <div style={{ fontSize: '0.72rem', color: '#64748b' }}>Authorized Diagnostic Release</div>
                </div>
              </div>
            </div>

            <div className="modal-footer no-print" style={{ borderTopColor: '#e2e8f0', background: '#f8fafc' }}>
              <button
                type="button"
                onClick={() => setReportVisit(null)}
                className="btn btn-secondary"
                style={{ color: '#000', borderColor: '#cbd5e1' }}
              >
                Close
              </button>
              <button
                type="button"
                onClick={() => window.print()}
                className="btn btn-primary"
              >
                <Printer size={15} />
                <span>Print Diagnostic Report</span>
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
