import mammoth from 'mammoth';
import type { ExtractedRecord, GenderType, Patient } from '../types';

export interface ParseDocxResult {
  fileName: string;
  fileHash: string;
  extractedRecords: ExtractedRecord[];
  rawTextPreview: string;
  tableCount: number;
  paragraphCount: number;
  conversionWarnings: string[];
}

/**
 * Calculates a simple checksum hash of the file buffer to prevent re-importing the identical file twice.
 */
export async function calculateFileHash(buffer: ArrayBuffer): Promise<string> {
  const hashBuffer = await crypto.subtle.digest('SHA-256', buffer);
  const hashArray = Array.from(new Uint8Array(hashBuffer));
  return hashArray.map((b) => b.toString(16).padStart(2, '0')).join('');
}

/**
 * Parses a .docx ArrayBuffer into structured patient candidates, inspecting tables and paragraphs.
 */
export async function parseDocxDocument(
  file: File,
  existingPatients: Patient[]
): Promise<ParseDocxResult> {
  const arrayBuffer = await file.arrayBuffer();
  const fileHash = await calculateFileHash(arrayBuffer);

  // Convert to HTML to preserve tables and structural blocks
  const htmlResult = await mammoth.convertToHtml({ arrayBuffer });
  const textResult = await mammoth.extractRawText({ arrayBuffer });

  const rawHtml = htmlResult.value;
  const rawText = textResult.value;
  const conversionWarnings = htmlResult.messages.map((m) => `${m.type}: ${m.message}`);

  // Create DOM parser to traverse HTML tables and paragraphs safely
  const parser = new DOMParser();
  const doc = parser.parseFromString(rawHtml, 'text/html');

  const tables = Array.from(doc.querySelectorAll('table'));
  const paragraphs = Array.from(doc.querySelectorAll('p'));

  const candidateRecords: Partial<ExtractedRecord>[] = [];

  // 1. Extract from Tables
  for (const table of tables) {
    const rows = Array.from(table.querySelectorAll('tr'));
    if (rows.length < 2) continue;

    // Detect header row
    const headers = Array.from(rows[0].querySelectorAll('th, td')).map((cell) =>
      (cell.textContent || '').trim().toLowerCase()
    );

    // Header index mapping
    const nameIdx = headers.findIndex((h) => h.includes('name') || h.includes('patient'));
    const ageIdx = headers.findIndex((h) => h.includes('age') || h.includes('yrs') || h.includes('years'));
    const genderIdx = headers.findIndex((h) => h.includes('sex') || h.includes('gender'));
    const phoneIdx = headers.findIndex((h) => h.includes('phone') || h.includes('tel') || h.includes('mobile'));
    const idIdx = headers.findIndex((h) => h.includes('no') || h.includes('id') || h.includes('number') || h.includes('card'));
    const dateIdx = headers.findIndex((h) => h.includes('date'));
    const testIdx = headers.findIndex((h) => h.includes('test') || h.includes('investigation'));
    const resultIdx = headers.findIndex((h) => h.includes('result') || h.includes('finding'));

    for (let i = 1; i < rows.length; i++) {
      const cells = Array.from(rows[i].querySelectorAll('td')).map((cell) => (cell.textContent || '').trim());
      if (cells.length === 0 || cells.every((c) => !c)) continue;

      const fullName = nameIdx !== -1 ? cells[nameIdx] : cells[0] || '';
      if (!fullName || fullName.length < 2) continue;

      const ageStr = ageIdx !== -1 ? cells[ageIdx] : '';
      const ageYears = ageStr ? parseInt(ageStr.replace(/\D/g, ''), 10) : undefined;

      const genderRaw = genderIdx !== -1 ? cells[genderIdx] : '';
      let gender: GenderType = 'Unknown';
      if (/^m(ale)?$/i.test(genderRaw)) gender = 'Male';
      else if (/^f(emale)?$/i.test(genderRaw)) gender = 'Female';

      const phone = phoneIdx !== -1 ? cells[phoneIdx] : undefined;
      const patientNumber = idIdx !== -1 ? cells[idIdx] : undefined;
      const visitDate = dateIdx !== -1 ? cells[dateIdx] : undefined;
      const testName = testIdx !== -1 ? cells[testIdx] : undefined;
      const testResult = resultIdx !== -1 ? cells[resultIdx] : undefined;

      candidateRecords.push({
        fullName,
        ageYears: isNaN(ageYears as number) ? undefined : ageYears,
        gender,
        phone,
        patientNumber,
        visitDate,
        testName,
        testResult,
      });
    }
  }

  // 2. If no tables or few records found, inspect paragraph key-value structures
  if (candidateRecords.length === 0) {
    let currentRec: Partial<ExtractedRecord> = {};

    for (const p of paragraphs) {
      const text = (p.textContent || '').trim();
      if (!text) continue;

      const nameMatch = text.match(/(?:patient\s*name|name)\s*:\s*([^,\n;]+)/i);
      const ageMatch = text.match(/(?:age)\s*:\s*(\d+)/i);
      const genderMatch = text.match(/(?:gender|sex)\s*:\s*(male|female|m|f)/i);
      const phoneMatch = text.match(/(?:phone|tel|mobile)\s*:\s*([+0-9\s-]+)/i);
      const idMatch = text.match(/(?:patient\s*(?:no|id|number)|id)\s*:\s*([A-Za-z0-9-]+)/i);
      const testMatch = text.match(/(?:test|investigation)\s*:\s*([^,\n;]+)/i);
      const resultMatch = text.match(/(?:result)\s*:\s*([^,\n;]+)/i);

      if (nameMatch) {
        if (currentRec.fullName) {
          candidateRecords.push(currentRec);
          currentRec = {};
        }
        currentRec.fullName = nameMatch[1].trim();
      }
      if (ageMatch) currentRec.ageYears = parseInt(ageMatch[1], 10);
      if (genderMatch) {
        currentRec.gender = /^m/i.test(genderMatch[1]) ? 'Male' : 'Female';
      }
      if (phoneMatch) currentRec.phone = phoneMatch[1].trim();
      if (idMatch) currentRec.patientNumber = idMatch[1].trim();
      if (testMatch) currentRec.testName = testMatch[1].trim();
      if (resultMatch) currentRec.testResult = resultMatch[1].trim();
    }

    if (currentRec.fullName) {
      candidateRecords.push(currentRec);
    }
  }

  // 3. Validation, Duplicate Identification, & Categorization
  const processedRecords: ExtractedRecord[] = [];
  const seenInFile = new Set<string>();

  for (let idx = 0; idx < candidateRecords.length; idx++) {
    const raw = candidateRecords[idx];
    const validationErrors: string[] = [];
    const tempId = `temp-import-${idx + 1}`;

    const fullName = (raw.fullName || '').trim();
    if (!fullName || fullName.length < 2) {
      validationErrors.push('Missing valid patient full name');
    }

    const normName = fullName.toLowerCase();
    const normPhone = raw.phone ? raw.phone.replace(/\D/g, '') : '';

    // Check duplicate inside same document
    const fileKey = `${normName}|${normPhone}`;
    if (seenInFile.has(fileKey)) {
      validationErrors.push('Duplicate record found within this Word document');
    } else {
      seenInFile.add(fileKey);
    }

    // Match against existing database patients
    let status: ExtractedRecord['status'] = validationErrors.length > 0 ? 'invalid' : 'valid';
    let matchedPatientId: string | undefined;
    let matchedPatientName: string | undefined;
    let matchedPatientNumber: string | undefined;

    if (status !== 'invalid') {
      const match = existingPatients.find((p) => {
        const pPhone = p.phone ? p.phone.replace(/\D/g, '') : '';
        const pName = p.full_name.trim().toLowerCase();
        // Exact phone match and name match
        if (normPhone && pPhone && normPhone.length >= 7 && normPhone === pPhone && normName === pName) {
          return true;
        }
        // Identical patient ID if provided in doc
        if (raw.patientNumber && p.patient_number.toLowerCase() === raw.patientNumber.toLowerCase()) {
          return true;
        }
        return false;
      });

      if (match) {
        status = 'duplicate';
        matchedPatientId = match.id;
        matchedPatientName = match.full_name;
        matchedPatientNumber = match.patient_number;
      } else {
        // Check for ambiguous match (same phone or very close name)
        const ambiguous = existingPatients.find((p) => {
          const pPhone = p.phone ? p.phone.replace(/\D/g, '') : '';
          const pName = p.full_name.trim().toLowerCase();
          if (normPhone && pPhone && normPhone.length >= 7 && normPhone === pPhone) return true;
          if (normName.length > 5 && pName === normName) return true;
          return false;
        });

        if (ambiguous) {
          status = 'ambiguous';
          matchedPatientId = ambiguous.id;
          matchedPatientName = ambiguous.full_name;
          matchedPatientNumber = ambiguous.patient_number;
        }
      }
    }

    processedRecords.push({
      tempId,
      fullName,
      patientNumber: raw.patientNumber,
      ageYears: raw.ageYears,
      gender: raw.gender || 'Unknown',
      phone: raw.phone,
      address: raw.address,
      visitDate: raw.visitDate,
      testName: raw.testName,
      testResult: raw.testResult,
      status,
      matchedExistingPatientId: matchedPatientId,
      matchedPatientName,
      matchedPatientNumber,
      validationErrors,
      selectedForImport: status === 'valid', // Default valid records pre-selected
    });
  }

  return {
    fileName: file.name,
    fileHash,
    extractedRecords: processedRecords,
    rawTextPreview: rawText.substring(0, 1500),
    tableCount: tables.length,
    paragraphCount: paragraphs.length,
    conversionWarnings,
  };
}
