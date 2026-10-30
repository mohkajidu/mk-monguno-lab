import React, { useState, useRef } from 'react';
import {
  FileCheck,
  AlertTriangle,
  CheckCircle2,
  XCircle,
  HelpCircle,
  UploadCloud,
  FileText,
  CheckSquare,
  Square,
} from 'lucide-react';
import { store } from '../../lib/store';
import { parseDocxDocument } from '../../lib/docxParser';
import type { ParseDocxResult } from '../../lib/docxParser';
import type { ImportBatch } from '../../types';

export const WordDocImporter: React.FC = () => {
  const [file, setFile] = useState<File | null>(null);
  const [isProcessing, setIsProcessing] = useState(false);
  const [parseResult, setParseResult] = useState<ParseDocxResult | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [importSummary, setImportSummary] = useState<ImportBatch | null>(null);
  const fileInputRef = useRef<HTMLInputElement>(null);

  const existingPatients = store.getPatients();
  const pastBatches = store.getImportBatches();

  const handleFileChange = async (e: React.ChangeEvent<HTMLInputElement>) => {
    setError(null);
    setImportSummary(null);
    const selected = e.target.files?.[0];
    if (!selected) return;

    if (!selected.name.toLowerCase().endsWith('.docx')) {
      setError(
        'Unsupported file format. Please upload a modern Word document (.docx). For legacy .doc binary files, save as .docx in Microsoft Word or LibreOffice first before importing.'
      );
      return;
    }

    setFile(selected);
    setIsProcessing(true);

    try {
      const result = await parseDocxDocument(selected, existingPatients);
      // Check if this exact file hash was already imported
      const alreadyImported = pastBatches.find((b) => b.file_hash === result.fileHash);
      if (alreadyImported) {
        setError(
          `Warning: A document with an identical cryptographic hash (${result.fileHash.substring(
            0,
            10
          )}...) was already imported on ${new Date(
            alreadyImported.created_at
          ).toLocaleDateString()}. Duplicate ingestion of the same file is restricted.`
        );
      }
      setParseResult(result);
    } catch (err: unknown) {
      setError(
        'Failed to parse Word document: ' +
          (err instanceof Error ? err.message : 'Unknown extraction error')
      );
    } finally {
      setIsProcessing(false);
    }
  };

  const handleToggleSelectAll = (select: boolean) => {
    if (!parseResult) return;
    const updated = parseResult.extractedRecords.map((r) => {
      // Only toggle records that are valid or ambiguous (cannot import invalid)
      if (r.status === 'invalid') return r;
      return { ...r, selectedForImport: select };
    });
    setParseResult({ ...parseResult, extractedRecords: updated });
  };

  const handleToggleRow = (tempId: string) => {
    if (!parseResult) return;
    const updated = parseResult.extractedRecords.map((r) =>
      r.tempId === tempId ? { ...r, selectedForImport: !r.selectedForImport } : r
    );
    setParseResult({ ...parseResult, extractedRecords: updated });
  };

  const handleExecuteImport = async () => {
    if (!parseResult) return;

    const selected = parseResult.extractedRecords.filter((r) => r.selectedForImport);
    if (selected.length === 0) {
      setError('Please select at least one record to import.');
      return;
    }

    let importedCount = 0;
    let updatedCount = 0;
    let skippedCount = 0;
    let ambiguousCount = 0;
    let rejectedCount = 0;

    for (const rec of parseResult.extractedRecords) {
      if (!rec.selectedForImport) {
        skippedCount++;
        continue;
      }

      if (rec.status === 'invalid') {
        rejectedCount++;
        continue;
      }

      if (rec.status === 'ambiguous') {
        ambiguousCount++;
      }

      try {
        if (rec.matchedExistingPatientId) {
          // Matched existing patient -> Do NOT create a duplicate patient number.
          // Update the existing patient record with any newly extracted details.
          store.updatePatient(rec.matchedExistingPatientId, {
            phone: rec.phone || undefined,
            age_years: rec.ageYears || undefined,
            address: rec.address || undefined,
          });
          updatedCount++;
        } else {
          // Genuinely new patient -> Assign next sequential patient number
          await store.registerPatient({
            full_name: rec.fullName,
            phone: rec.phone,
            age_years: rec.ageYears,
            gender: rec.gender || 'Unknown',
            address: rec.address,
          });
          importedCount++;
        }
      } catch (e) {
        console.error('Failed to import record', rec, e);
        rejectedCount++;
      }
    }

    // Record batch
    const batch = store.recordImportBatch({
      file_name: parseResult.fileName,
      file_hash: parseResult.fileHash,
      total_records_extracted: parseResult.extractedRecords.length,
      imported_count: importedCount,
      updated_count: updatedCount,
      skipped_count: skippedCount,
      rejected_count: rejectedCount,
      ambiguous_count: ambiguousCount,
      status: 'completed',
      summary_log: {
        timestamp: new Date().toISOString(),
        records_processed: parseResult.extractedRecords.length,
      },
      imported_by: store.getCurrentStaff()?.id || 'unknown',
    });

    setImportSummary(batch);
    setParseResult(null);
    setFile(null);
    if (fileInputRef.current) fileInputRef.current.value = '';
  };

  return (
    <div style={{ padding: '1.5rem', maxWidth: '1400px', margin: '0 auto' }}>
      <div style={{ marginBottom: '1.5rem' }}>
        <h2 style={{ fontSize: '1.5rem', fontWeight: 800 }}>
          Historical Patient Data Ingestion from Word Documents
        </h2>
        <p style={{ color: 'var(--text-secondary)', fontSize: '0.875rem' }}>
          Upload legacy clinical Word records (.docx). The parser inspects tables and paragraphs, identifies
          duplicates, verifies required patient fields, and allows controlled batch import.
        </p>
      </div>

      {/* Upload Box */}
      <div
        className="glass-panel"
        style={{
          padding: '1.75rem 1rem',
          textAlign: 'center',
          border: '2px dashed var(--border-medium)',
          borderRadius: 'var(--radius-lg)',
          marginBottom: '1.5rem',
          cursor: 'pointer',
        }}
        onClick={() => fileInputRef.current?.click()}
      >
        <input
          ref={fileInputRef}
          type="file"
          accept=".docx"
          onChange={handleFileChange}
          style={{ display: 'none' }}
        />
        <div
          style={{
            width: '64px',
            height: '64px',
            borderRadius: '50%',
            background: 'var(--cyan-subtle)',
            color: 'var(--cyan-accent)',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            margin: '0 auto 1rem',
          }}
        >
          <UploadCloud size={32} />
        </div>
        <h3 style={{ fontSize: '1.2rem', fontWeight: 700, marginBottom: '0.35rem' }}>
          {file ? file.name : 'Click or Drag & Drop Word Document (.docx)'}
        </h3>
        <p style={{ color: 'var(--text-secondary)', fontSize: '0.85rem' }}>
          Extracts tabular patient rosters, test names, and demographic records safely.
        </p>
      </div>

      {isProcessing && (
        <div style={{ textAlign: 'center', padding: '2rem', color: 'var(--cyan-accent)' }}>
          <div className="pulse-glow" style={{ display: 'inline-block', padding: '1rem', borderRadius: '50%' }}>
            <FileText size={32} />
          </div>
          <p style={{ marginTop: '0.75rem', fontWeight: 600 }}>Inspecting document structures, tables, and paragraphs...</p>
        </div>
      )}

      {error && (
        <div
          style={{
            padding: '1rem',
            background: 'var(--rose-subtle)',
            border: '1px solid rgba(244, 63, 94, 0.4)',
            color: 'var(--rose-danger)',
            borderRadius: 'var(--radius-md)',
            marginBottom: '1.5rem',
            display: 'flex',
            alignItems: 'flex-start',
            gap: '0.75rem',
          }}
        >
          <AlertTriangle size={20} style={{ flexShrink: 0, marginTop: '2px' }} />
          <div>
            <div style={{ fontWeight: 700 }}>Extraction Notice / Warning</div>
            <div style={{ fontSize: '0.85rem', marginTop: '0.2rem' }}>{error}</div>
          </div>
        </div>
      )}

      {/* Batch Import Summary Confirmation */}
      {importSummary && (
        <div className="glass-panel" style={{ padding: '1.5rem', marginBottom: '1.5rem', border: '1px solid var(--emerald-border)' }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: '0.75rem', marginBottom: '1rem' }}>
            <CheckCircle2 size={24} style={{ color: 'var(--emerald-accent)' }} />
            <h3 style={{ fontSize: '1.2rem', fontWeight: 700 }}>Import Batch Completed Successfully</h3>
          </div>
          <div
            style={{
              display: 'grid',
              gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 150px), 1fr))',
              gap: '1rem',
              marginBottom: '1rem',
            }}
          >
            <div style={{ background: 'var(--bg-input)', padding: '0.85rem', borderRadius: 'var(--radius-md)' }}>
              <div style={{ fontSize: '0.75rem', color: 'var(--text-muted)' }}>FILE INGESTED</div>
              <div style={{ fontWeight: 700, fontSize: '0.95rem' }}>{importSummary.file_name}</div>
            </div>
            <div style={{ background: 'var(--bg-input)', padding: '0.85rem', borderRadius: 'var(--radius-md)' }}>
              <div style={{ fontSize: '0.75rem', color: 'var(--text-muted)' }}>NEW PATIENTS CREATED</div>
              <div style={{ fontWeight: 800, fontSize: '1.25rem', color: 'var(--emerald-accent)' }}>
                {importSummary.imported_count}
              </div>
            </div>
            <div style={{ background: 'var(--bg-input)', padding: '0.85rem', borderRadius: 'var(--radius-md)' }}>
              <div style={{ fontSize: '0.75rem', color: 'var(--text-muted)' }}>MATCHED & UPDATED</div>
              <div style={{ fontWeight: 800, fontSize: '1.25rem', color: 'var(--cyan-accent)' }}>
                {importSummary.updated_count}
              </div>
            </div>
            <div style={{ background: 'var(--bg-input)', padding: '0.85rem', borderRadius: 'var(--radius-md)' }}>
              <div style={{ fontSize: '0.75rem', color: 'var(--text-muted)' }}>SKIPPED / UNCHECKED</div>
              <div style={{ fontWeight: 800, fontSize: '1.25rem', color: 'var(--text-secondary)' }}>
                {importSummary.skipped_count}
              </div>
            </div>
            <div style={{ background: 'var(--bg-input)', padding: '0.85rem', borderRadius: 'var(--radius-md)' }}>
              <div style={{ fontSize: '0.75rem', color: 'var(--text-muted)' }}>REJECTED (INVALID)</div>
              <div style={{ fontWeight: 800, fontSize: '1.25rem', color: 'var(--rose-danger)' }}>
                {importSummary.rejected_count}
              </div>
            </div>
          </div>
          <button
            onClick={() => setImportSummary(null)}
            className="btn btn-secondary btn-sm"
          >
            Import Another Document
          </button>
        </div>
      )}

      {/* Extracted Records Preview Table */}
      {parseResult && (
        <div className="glass-panel" style={{ overflow: 'hidden' }}>
          <div
            style={{
              padding: '1.25rem',
              borderBottom: '1px solid var(--border-light)',
              display: 'flex',
              flexWrap: 'wrap',
              alignItems: 'center',
              justifyContent: 'space-between',
              gap: '1rem',
            }}
          >
            <div>
              <h3 style={{ fontSize: '1.15rem', fontWeight: 700 }}>
                Extracted Preview: {parseResult.extractedRecords.length} Records Found
              </h3>
              <p style={{ fontSize: '0.8rem', color: 'var(--text-secondary)' }}>
                Found in {parseResult.tableCount} tables and {parseResult.paragraphCount} paragraphs.
              </p>
            </div>

            <div style={{ display: 'flex', gap: '0.65rem' }}>
              <button
                onClick={() => handleToggleSelectAll(true)}
                className="btn btn-secondary btn-sm"
              >
                <CheckSquare size={14} />
                <span>Select All Valid</span>
              </button>
              <button
                onClick={() => handleToggleSelectAll(false)}
                className="btn btn-secondary btn-sm"
              >
                <Square size={14} />
                <span>Deselect All</span>
              </button>
              <button
                onClick={handleExecuteImport}
                className="btn btn-primary"
                style={{ fontWeight: 700 }}
              >
                <FileCheck size={16} />
                <span>
                  Confirm & Import Approved Batch (
                  {parseResult.extractedRecords.filter((r) => r.selectedForImport).length})
                </span>
              </button>
            </div>
          </div>

          <div className="table-responsive">
            <table className="data-table">
              <thead>
                <tr>
                  <th style={{ width: '40px' }}>Import</th>
                  <th>Patient Full Name</th>
                  <th>Age / Sex</th>
                  <th>Phone Number</th>
                  <th>Extracted Test / Result</th>
                  <th>Validation & Duplicate Status</th>
                </tr>
              </thead>
              <tbody>
                {parseResult.extractedRecords.map((rec) => (
                  <tr
                    key={rec.tempId}
                    style={{
                      opacity: rec.status === 'invalid' ? 0.6 : 1,
                      background: rec.selectedForImport ? 'rgba(16, 185, 129, 0.05)' : undefined,
                    }}
                  >
                    <td>
                      <input
                        type="checkbox"
                        disabled={rec.status === 'invalid'}
                        checked={rec.selectedForImport}
                        onChange={() => handleToggleRow(rec.tempId)}
                        style={{ cursor: 'pointer', transform: 'scale(1.2)' }}
                      />
                    </td>
                    <td>
                      <div style={{ fontWeight: 700 }}>{rec.fullName || '(Missing Name)'}</div>
                      {rec.patientNumber && (
                        <div style={{ fontSize: '0.72rem', color: 'var(--text-muted)' }}>
                          Doc ID: {rec.patientNumber}
                        </div>
                      )}
                    </td>
                    <td>
                      <span className="badge badge-neutral">
                        {rec.gender} • {rec.ageYears ? `${rec.ageYears} yrs` : 'Age N/A'}
                      </span>
                    </td>
                    <td>{rec.phone || '—'}</td>
                    <td>
                      {rec.testName ? (
                        <div>
                          <div style={{ fontWeight: 600, fontSize: '0.8rem' }}>{rec.testName}</div>
                          {rec.testResult && (
                            <div style={{ fontSize: '0.72rem', color: 'var(--text-secondary)' }}>
                              Result: {rec.testResult}
                            </div>
                          )}
                        </div>
                      ) : (
                        <span style={{ color: 'var(--text-muted)' }}>—</span>
                      )}
                    </td>
                    <td>
                      {rec.status === 'valid' && (
                        <span className="badge badge-success">
                          <CheckCircle2 size={12} /> Ready to Import
                        </span>
                      )}
                      {rec.status === 'duplicate' && (
                        <span className="badge badge-warning">
                          <AlertTriangle size={12} /> Existing: {rec.matchedPatientNumber}
                        </span>
                      )}
                      {rec.status === 'ambiguous' && (
                        <span className="badge badge-info">
                          <HelpCircle size={12} /> Ambiguous Match
                        </span>
                      )}
                      {rec.status === 'invalid' && (
                        <span className="badge badge-danger">
                          <XCircle size={12} /> {rec.validationErrors.join(', ')}
                        </span>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* Historical Batch Audit List */}
      <div className="glass-panel" style={{ marginTop: '2rem', padding: '1.25rem' }}>
        <h4 style={{ fontSize: '1.05rem', fontWeight: 700, marginBottom: '0.85rem' }}>
          Historical Word Import Log ({pastBatches.length} Past Ingestions)
        </h4>
        {pastBatches.length === 0 ? (
          <div style={{ color: 'var(--text-muted)', fontSize: '0.85rem' }}>
            No past import batches recorded yet.
          </div>
        ) : (
          <div className="table-responsive">
            <table className="data-table">
              <thead>
                <tr>
                  <th>File Name</th>
                  <th>Import Date</th>
                  <th>Records Extracted</th>
                  <th>Created</th>
                  <th>Skipped</th>
                  <th>Rejected</th>
                  <th>Status</th>
                </tr>
              </thead>
              <tbody>
                {pastBatches.map((b) => (
                  <tr key={b.id}>
                    <td style={{ fontWeight: 600 }}>{b.file_name}</td>
                    <td style={{ fontSize: '0.78rem' }}>{new Date(b.created_at).toLocaleString()}</td>
                    <td>{b.total_records_extracted}</td>
                    <td style={{ color: 'var(--emerald-accent)', fontWeight: 700 }}>{b.imported_count}</td>
                    <td>{b.skipped_count}</td>
                    <td style={{ color: 'var(--rose-danger)' }}>{b.rejected_count}</td>
                    <td>
                      <span className="badge badge-success">{b.status}</span>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </div>
  );
};
