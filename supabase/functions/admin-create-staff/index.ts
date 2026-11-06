// supabase/functions/admin-create-staff/index.ts
// Supabase Edge Function: Admin Create Staff
// Securely provisions a new laboratory staff member in Supabase Auth & public.staff_profiles
// Execution requires an active authenticated superuser session.

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.39.8';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

interface CreateStaffPayload {
  email: string;
  full_name: string;
  role: 'superuser' | 'normal_user';
  phone?: string;
  can_enter_results?: boolean;
  can_review_results?: boolean;
  can_add_lab_tests?: boolean;
  temporary_password?: string;
}

function jsonResponse(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders,
      'Content-Type': 'application/json',
    },
  });
}

function generateSecurePassword(length = 16): string {
  const charset = 'abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789!@#$%&*';
  const array = new Uint8Array(length);
  crypto.getRandomValues(array);
  let result = '';
  for (let i = 0; i < length; i++) {
    result += charset[array[i] % charset.length];
  }
  return result;
}

Deno.serve(async (req: Request) => {
  // Handle CORS preflight
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  if (req.method !== 'POST') {
    return jsonResponse({ error: 'Method not allowed. Use POST.' }, 405);
  }

  try {
    // 1. Validate Caller Authentication Header
    const authHeader = req.headers.get('Authorization');
    if (!authHeader || !authHeader.startsWith('Bearer ')) {
      return jsonResponse({ error: 'Unauthorized: Missing or invalid Authorization header.' }, 401);
    }

    const token = authHeader.replace('Bearer ', '').trim();
    if (!token) {
      return jsonResponse({ error: 'Unauthorized: Bearer token is empty.' }, 401);
    }

    // 2. Load Environment Variables
    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const supabaseAnonKey = Deno.env.get('SUPABASE_ANON_KEY');
    const supabaseServiceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');

    if (!supabaseUrl || !supabaseAnonKey || !supabaseServiceRoleKey) {
      console.error('Missing server environment variables: SUPABASE_URL, ANON, or SERVICE_ROLE_KEY.');
      return jsonResponse({ error: 'Server configuration error: missing database credentials.' }, 500);
    }

    // 3. Authenticate the Caller via Anon Client with Caller's JWT
    const callerClient = createClient(supabaseUrl, supabaseAnonKey, {
      global: { headers: { Authorization: authHeader } },
      auth: { persistSession: false },
    });

    const { data: { user: callerUser }, error: callerAuthError } = await callerClient.auth.getUser();
    if (callerAuthError || !callerUser) {
      return jsonResponse({ error: 'Unauthorized: Invalid, expired, or revoked session token.' }, 401);
    }

    // 4. Initialize Admin Client with Service Role Key
    const supabaseAdmin = createClient(supabaseUrl, supabaseServiceRoleKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    // 5. Verify Server-Side that the Caller is an Active Superuser in staff_profiles
    const { data: callerProfile, error: callerProfileError } = await supabaseAdmin
      .from('staff_profiles')
      .select('id, role, is_active, full_name')
      .eq('auth_user_id', callerUser.id)
      .maybeSingle();

    if (callerProfileError) {
      console.error('Failed to query caller staff profile:', callerProfileError);
      return jsonResponse({ error: 'Failed to verify caller staff authorization.' }, 500);
    }

    if (!callerProfile) {
      return jsonResponse({ error: 'Access Denied: Caller is not registered in laboratory staff profiles.' }, 403);
    }

    if (callerProfile.role !== 'superuser') {
      return jsonResponse({ error: 'Access Denied: Only superusers can provision laboratory staff accounts.' }, 403);
    }

    if (!callerProfile.is_active) {
      return jsonResponse({ error: 'Access Denied: Caller laboratory staff profile is deactivated.' }, 403);
    }

    // 6. Parse and Validate Request Payload
    let payload: CreateStaffPayload;
    try {
      payload = await req.json();
    } catch {
      return jsonResponse({ error: 'Invalid JSON body.' }, 400);
    }

    const { email, full_name, role, phone, can_enter_results, can_review_results, can_add_lab_tests, temporary_password } = payload;

    if (!email || typeof email !== 'string' || !email.includes('@')) {
      return jsonResponse({ error: 'Validation failed: A valid email address is required.' }, 400);
    }

    const normalizedEmail = email.trim().toLowerCase();

    if (!full_name || typeof full_name !== 'string' || full_name.trim().length < 2) {
      return jsonResponse({ error: 'Validation failed: Full name must be at least 2 characters.' }, 400);
    }

    if (role !== 'superuser' && role !== 'normal_user') {
      return jsonResponse({ error: "Validation failed: Role must be either 'superuser' or 'normal_user'." }, 400);
    }

    // Determine permissions
    const canEnter = role === 'superuser' ? true : Boolean(can_enter_results);
    const canReview = role === 'superuser' ? true : Boolean(can_review_results);
    const canAddTests = role === 'superuser' ? true : Boolean(can_add_lab_tests);

    // Password setup: validate temporary password or generate a cryptographically strong one
    // Preserves the exact password without trimming, normalizing, or modifying characters
    let initialPassword = typeof temporary_password === 'string' && temporary_password.length > 0
      ? temporary_password
      : '';
    let autoGenerated = false;

    if (initialPassword) {
      if (initialPassword.length < 8) {
        return jsonResponse({ error: 'Validation failed: Password must be at least 8 characters in length.' }, 400);
      }
    } else {
      initialPassword = generateSecurePassword(16);
      autoGenerated = true;
    }

    // 7. Check for Existing Email in staff_profiles
    const { data: existingProfile, error: existingCheckError } = await supabaseAdmin
      .from('staff_profiles')
      .select('id, email')
      .ilike('email', normalizedEmail)
      .maybeSingle();

    if (existingCheckError) {
      console.error('Error checking duplicate staff profile email:', existingCheckError);
      return jsonResponse({ error: 'Database verification failed while checking existing email.' }, 500);
    }

    if (existingProfile) {
      return jsonResponse({ error: `A staff profile with email '${normalizedEmail}' already exists.` }, 409);
    }

    // 8. Create Supabase Auth User via Admin API
    const { data: createdAuthData, error: authCreationError } = await supabaseAdmin.auth.admin.createUser({
      email: normalizedEmail,
      password: initialPassword,
      email_confirm: true,
      user_metadata: {
        full_name: full_name.trim(),
        role,
        provisioned_by: callerProfile.id,
      },
    });

    if (authCreationError || !createdAuthData?.user) {
      const errMsg = authCreationError?.message || 'Authentication user creation failed.';
      console.error('Supabase Auth user creation error:', errMsg);
      return jsonResponse({ error: `Auth account creation failed: ${errMsg}` }, 400);
    }

    const newAuthUserId = createdAuthData.user.id;

    // 9. Insert Matching public.staff_profiles Record
    const { data: newProfile, error: profileInsertError } = await supabaseAdmin
      .from('staff_profiles')
      .insert({
        auth_user_id: newAuthUserId,
        email: normalizedEmail,
        full_name: full_name.trim(),
        role,
        phone: phone ? phone.trim() : null,
        is_active: true,
        can_enter_results: canEnter,
        can_review_results: canReview,
        can_add_lab_tests: canAddTests,
      })
      .select()
      .single();

    // 10. Compensating Transaction / Safe Cleanup if Profile Insert Fails
    if (profileInsertError || !newProfile) {
      console.error('Profile insertion failed. Initiating compensating rollback of Auth user:', newAuthUserId, profileInsertError);
      try {
        await supabaseAdmin.auth.admin.deleteUser(newAuthUserId);
        console.log('Compensating rollback complete: orphaned auth user deleted.');
      } catch (rollbackError) {
        console.error('CRITICAL: Compensating rollback failed to delete orphaned auth user:', newAuthUserId, rollbackError);
      }

      return jsonResponse({
        error: `Database profile creation failed: ${profileInsertError?.message || 'Insert error'}. Auth account was rolled back.`,
      }, 500);
    }

    // 11. Write Audit Log Event
    try {
      await supabaseAdmin.from('audit_logs').insert({
        staff_id: callerProfile.id,
        staff_name: callerProfile.full_name,
        action: 'CREATE_STAFF_ACCOUNT',
        entity_type: 'staff_profiles',
        entity_id: newProfile.id,
        new_values: {
          provisioned_email: normalizedEmail,
          provisioned_role: role,
          auth_user_id: newAuthUserId,
          authorized_by: callerProfile.full_name,
        },
      });
    } catch (auditErr) {
      console.warn('Non-blocking audit log failure:', auditErr);
    }

    // 12. Return Structured Success Response
    return jsonResponse(
      {
        success: true,
        message: 'Laboratory staff account provisioned successfully.',
        profile: newProfile,
        credentials: {
          email: normalizedEmail,
          temporary_password: initialPassword,
          auto_generated: autoGenerated,
        },
      },
      201
    );
  } catch (unexpectedError: any) {
    console.error('Unexpected error in admin-create-staff function:', unexpectedError);
    return jsonResponse(
      { error: 'An unexpected internal error occurred during staff account provisioning.' },
      500
    );
  }
});
