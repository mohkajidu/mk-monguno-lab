import React from 'react';
import { X, Printer } from 'lucide-react';
import type { PatientVisit, Patient, TestResult, OrderedTest } from '../../types';
import { store } from '../../lib/store';

export interface DiagnosticReportModalProps {
  visit: PatientVisit | null;
  onClose: () => void;
  patient?: Patient | null;
  results?: TestResult[] | null;
}

export const DiagnosticReportModal: React.FC<DiagnosticReportModalProps> = ({
  visit,
  onClose,
  patient: propPatient,
  results: propResults,
}) => {
  if (!visit) return null;

  const allResults = propResults || store.getTestResults();
  const patient = propPatient || visit.patient;

  const ageDisplay = patient?.age_years !== null && patient?.age_years !== undefined
    ? `${patient.age_years} yrs`
    : patient?.raw_age_input
      ? patient.raw_age_input
      : patient?.age_category === 'Adult'
        ? 'Ad'
        : patient?.age_category === 'Child'
          ? 'Child'
          : 'N/A';

  // Gather clinical comments from results or visit notes
  const visitComments = (visit.ordered_tests
    ?.map((ot) => allResults.find((r) => r.ordered_test_id === ot.id)?.clinical_notes)
    .filter(Boolean) || []) as string[];
  const combinedComment = visitComments.length > 0
    ? visitComments.join('; ')
    : (visit.notes || '');

  // Format date and time for the top header matching reference green-marked section
  const now = new Date();
  const pad = (n: number) => String(n).padStart(2, '0');
  const printHeaderDateTime = `${pad(now.getDate())}/${pad(now.getMonth() + 1)}/${now.getFullYear()}, ${pad(now.getHours())}:${pad(now.getMinutes())}`;

  // Find all ordered tests with their corresponding test results
  const orderedWithResults: Array<{ orderedTest: OrderedTest; result?: TestResult }> = (
    visit.ordered_tests || []
  ).map((ot) => ({
    orderedTest: ot,
    result: allResults.find((r) => r.ordered_test_id === ot.id),
  }));

  const handlePrint = () => {
    window.print();
  };

  return (
    <div className="modal-overlay" onClick={onClose} id="diagnostic-report-modal-overlay">
      <div
        className="modal-content"
        style={{ maxWidth: '820px', background: '#fff', color: '#000' }}
        onClick={(e) => e.stopPropagation()}
        id="diagnostic-report-modal-content"
      >
        {/* On-screen Modal Header (Excluded from Print) */}
        <div className="modal-header no-print" style={{ borderBottomColor: '#e2e8f0', background: '#f8fafc' }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
            <span style={{ fontSize: '1.1rem' }}>🔬</span>
            <h3 style={{ fontSize: '1rem', fontWeight: 700, color: '#0f172a' }}>
              Diagnostic Laboratory Report — {visit.visit_number}
            </h3>
          </div>
          <button
            onClick={onClose}
            className="btn btn-secondary btn-sm"
            style={{ color: '#000', borderColor: '#cbd5e1' }}
          >
            <X size={15} />
          </button>
        </div>

        {/* Printable Document Body */}
        <div
          className="modal-body printable-document"
          style={{
            padding: '2.5rem 3rem',
            fontFamily: 'system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif',
            color: '#000',
            background: '#fff',
          }}
          id="diagnostic-report-printable-document"
        >
          {/* Topmost Universal Print Header (Date/Time Left, Centered Title — Matches Green Box Exactly) */}
          <div
            className="universal-print-header"
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              borderBottom: '1px solid #cbd5e1',
              paddingBottom: '0.45rem',
              marginBottom: '1.5rem',
              fontSize: '0.8rem',
              color: '#334155',
              fontFamily: 'system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif',
            }}
          >
            <div style={{ minWidth: '130px' }}>{printHeaderDateTime}</div>
            <div style={{ fontWeight: 700, flex: 1, textAlign: 'center', letterSpacing: '0.01em' }}>
              MK MONGUNO DIAGNOSTIC LABORATORY — Laboratory Information System
            </div>
            <div style={{ minWidth: '130px', textAlign: 'right' }}></div>
          </div>

          {/* Laboratory Branding Header: Heartbeat Logo Left + Cyan Contact Card Right */}
          <div
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'flex-start',
              marginBottom: '2rem',
              gap: '1.5rem',
            }}
          >
            {/* Left: Heartbeat SVG wave & Green Heart + Lab Name */}
            <div style={{ display: 'flex', alignItems: 'center', gap: '0.85rem' }}>
              <svg
                width="52"
                height="52"
                viewBox="0 0 48 48"
                fill="none"
                xmlns="http://www.w3.org/2000/svg"
                style={{ flexShrink: 0 }}
              >
                <path
                  d="M4 24h8l4-10 6 22 5-14 4 6h13"
                  stroke="#16a34a"
                  strokeWidth="3.2"
                  strokeLinecap="round"
                  strokeLinejoin="round"
                />
                <path
                  d="M27 9c-2 0-3.5 1.5-4 2.8-.5-1.3-2-2.8-4-2.8-2.5 0-4.5 2-4.5 4.5 0 4 8.5 9.5 8.5 9.5s8.5-5.5 8.5-9.5c0-2.5-2-4.5-4.5-4.5z"
                  fill="#22c55e"
                  opacity="0.85"
                />
              </svg>
              <div>
                <div
                  style={{
                    fontSize: '1.4rem',
                    fontWeight: 900,
                    letterSpacing: '-0.02em',
                    color: '#0f172a',
                    lineHeight: 1.15,
                  }}
                >
                  MK MONGUNO
                </div>
                <div
                  style={{
                    fontSize: '0.92rem',
                    fontWeight: 800,
                    color: '#16a34a',
                    letterSpacing: '0.04em',
                  }}
                >
                  MEDICAL SERVICES
                </div>
              </div>
            </div>

            {/* Right: Solid Cyan Contact Card */}
            <div
              style={{
                background: '#55d0e0',
                color: '#000',
                borderRadius: '8px',
                padding: '8px 14px',
                textAlign: 'right',
                fontSize: '0.75rem',
                fontWeight: 800,
                lineHeight: 1.45,
                letterSpacing: '0.02em',
                maxWidth: '280px',
              }}
            >
              <div>MADUGANARI JUNCTION, BESIDE</div>
              <div>MK MONGUNO FILLING STATION.</div>
              <div>SHOP NO B28</div>
              <div style={{ fontWeight: 900, fontSize: '0.82rem', marginTop: '2px' }}>09167222733</div>
            </div>
          </div>

          {/* Patient Demographics */}
          <div
            style={{
              marginBottom: '2rem',
              display: 'flex',
              flexDirection: 'column',
              gap: '0.35rem',
              fontSize: '0.95rem',
              color: '#000',
            }}
          >
            <div>
              <strong>Name: </strong>
              <span>{patient?.full_name || 'N/A'}</span>
            </div>
            <div>
              <strong>Patient Id; </strong>
              <span>{patient?.patient_number || 'N/A'}</span>
            </div>
            <div>
              <strong>Gender: </strong>
              <span>{patient?.gender || 'N/A'}</span>
            </div>
            <div>
              <strong>Age: </strong>
              <span>{ageDisplay}</span>
            </div>
          </div>

          {/* Centered Underlined Test Result Heading */}
          <div style={{ textAlign: 'center', marginBottom: '2rem' }}>
            <span
              style={{
                fontSize: '1.15rem',
                fontWeight: 800,
                textDecoration: 'underline',
                color: '#000',
              }}
            >
              Test Result:
            </span>
          </div>

          {/* Stacked Diagnostic Test Findings (No Table Grids) */}
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: '1.25rem',
              fontSize: '0.95rem',
              color: '#000',
            }}
          >
            {orderedWithResults.map(({ orderedTest: ot, result: r }) => (
              <div
                key={ot.id}
                className="page-break-avoid"
                style={{
                  display: 'flex',
                  flexDirection: 'column',
                  gap: '0.2rem',
                  pageBreakInside: 'avoid',
                  breakInside: 'avoid',
                }}
              >
                <div>
                  <strong>Test: </strong>
                  <span>{ot.test_name}</span>
                </div>
                <div>
                  <strong>Result: </strong>
                  <span style={{ fontWeight: 700 }}>{r?.result_value || 'Pending analysis'}</span>
                </div>
              </div>
            ))}
          </div>

          {/* Optional Concluding Comment Section */}
          {combinedComment.trim() && (
            <div
              className="page-break-avoid"
              style={{
                marginTop: '2rem',
                paddingTop: '1rem',
                borderTop: '1px dashed #cbd5e1',
                fontSize: '0.95rem',
                lineHeight: 1.6,
                color: '#000',
                pageBreakInside: 'avoid',
                breakInside: 'avoid',
              }}
            >
              <strong>Comment: </strong>
              <span>{combinedComment.trim()}</span>
            </div>
          )}
        </div>

        {/* On-screen Modal Footer (Excluded from Print) */}
        <div
          className="modal-footer no-print"
          style={{ borderTopColor: '#e2e8f0', background: '#f8fafc' }}
        >
          <button
            type="button"
            onClick={onClose}
            className="btn btn-secondary"
            style={{ color: '#000', borderColor: '#cbd5e1' }}
          >
            Close
          </button>
          <button
            type="button"
            onClick={handlePrint}
            className="btn btn-primary"
            id="btn-print-diagnostic-report"
          >
            <Printer size={15} />
            <span>Print Diagnostic Report</span>
          </button>
        </div>
      </div>
    </div>
  );
};
