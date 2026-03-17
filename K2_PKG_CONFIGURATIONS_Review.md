# Oracle PL/SQL Package Review: `K2_PKG_CONFIGURATIONS`
**Target Environment:** Oracle APEX 24.2
**Review Date:** 2026-03-17
**Reviewer:** Senior Oracle APEX & PL/SQL Architect

---

## Executive Summary

The package acts as a PL/SQL integration layer between Oracle APEX and a K2 Workflow REST API. It handles inbox/outbox management, procedure instances, action history, user delegation, and DDL utilities. While the core architecture is reasonable, the review uncovered **three critical security vulnerabilities**, **one runtime bug**, and numerous performance, maintainability, and APEX-compatibility issues that must be addressed before this package is placed in production.

---

## 1. APEX Compatibility

### 1.1 `V()` Used as Default Parameter Values — RISK: MEDIUM

**Problem:**
Functions in the package spec declare defaults such as:
```sql
P_USER IN VARCHAR2 DEFAULT V('APP_USER')
P_APPLICATION_ID IN NUMBER DEFAULT V('APP_ID')
```
`V()` requires an active APEX session. These defaults silently return `NULL` when the package is invoked outside APEX context (scheduled jobs, Oracle REST Data Services handlers, direct DB calls, background APEX jobs).

**Corrected approach:**
```sql
-- In the spec, keep V() for APEX convenience but document the limitation
-- In the body, guard against NULL where it matters:
FUNCTION GET_INBOX(
    P_USER           IN VARCHAR2 DEFAULT NULL,
    P_APPLICATION_ID IN NUMBER   DEFAULT NULL
) RETURN INBOX_TAB PIPELINED IS
    l_user   VARCHAR2(255) := NVL(P_USER, V('APP_USER'));
    l_app_id NUMBER        := NVL(P_APPLICATION_ID, TO_NUMBER(V('APP_ID')));
BEGIN
    ...
END;
```

**Why better:** Callers outside APEX can pass explicit values; APEX callers still benefit from the auto-populated default.

---

### 1.2 `RESULT_CACHE` on a Function That Makes REST Calls — RISK: CRITICAL

**Problem (line 57–88 of body):**
```sql
FUNCTION GET_PROCEDURES_BY_USER(p_user IN VARCHAR2)
RETURN VARCHAR2 RESULT_CACHE IS
BEGIN
    ...
    l_resp := apex_web_service.make_rest_request(...);  -- REST call inside RESULT_CACHE!
    RETURN TO_CHAR(l_resp);
END;
```
`RESULT_CACHE` caches the return value in the shared pool. Once the first call's result is cached, **all subsequent callers get the same stale JSON** regardless of changes in the external system. Oracle may also raise `ORA-32036` at parse time since `APEX_WEB_SERVICE` has side effects. This function is also declared `RESULT_CACHE` in the spec, compounding the issue.

**Corrected code:**
```sql
-- Remove RESULT_CACHE entirely. The underlying GET_WF_SERVER already uses RESULT_CACHE.
FUNCTION GET_PROCEDURES_BY_USER(p_user IN VARCHAR2)
RETURN VARCHAR2 IS
    l_resp     CLOB;
    l_rest_url VARCHAR2(1000);
BEGIN
    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/GetProceduresByUser';

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE
    );

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'POST',
        p_body        => apex_json.stringify(apex_json.object_t('userName', p_user))
    );

    RETURN TO_CHAR(l_resp);
END GET_PROCEDURES_BY_USER;
```
**Why better:** `RESULT_CACHE` is only valid for pure, side-effect-free functions. REST calls are neither.

---

### 1.3 Mutable Package-Level Public State — RISK: MEDIUM

**Problem (spec lines 2–3):**
```sql
G_WF_NAME VARCHAR2(4000);
G_WF_LINK VARCHAR2(4000);
```
These are **public** package globals reassigned on almost every function call. In Oracle APEX with connection pooling, database sessions can be reused across different users' requests. A stale value from a previous user's session is visible to the next user's session using that connection. `G_WF_NAME` is never assigned anywhere in the body — dead code.

**Corrected approach:**
```sql
-- In spec: remove G_WF_NAME and G_WF_LINK entirely.
-- In body: use the already-implemented private cached function:
-- g_wf_link_k2_api and g_wf_link_inited (private, already exists but unused)

-- Every function should call:
l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/...';
```
**Why better:** Private state is safer. The private caching function `get_wf_link_cached` was already written but never used — use it consistently instead of `G_WF_LINK`.

---

## 2. Security

### 2.1 SQL Injection via Unvalidated Dynamic WHERE Clause — RISK: CRITICAL

**Problem — `DynamicUpdate` (lines 1372–1420) and `TABLE_UPDATE` (lines 2415–2463):**
```sql
-- DANGEROUS: p_table_name and p_conditions are injected raw
sql_query := 'UPDATE ' || p_table_name || ' SET ';
...
sql_query := sql_query || ' WHERE ' || p_conditions;  -- DIRECT INJECTION
EXECUTE IMMEDIATE sql_query;
```
`p_table_name` has **no validation**. `p_conditions` is passed **verbatim** into the WHERE clause, allowing an attacker to execute arbitrary SQL (e.g., `1=1; DROP TABLE employees;--`). Even the values section, while escaped for single quotes, is still vulnerable for column names.

**Note:** Both `DynamicUpdate` and `TABLE_UPDATE` are **identical duplicates** — consolidate into one.

**Corrected code:**
```sql
PROCEDURE DynamicUpdate(
    p_table_name  IN VARCHAR2,
    p_columns     IN VARCHAR2,
    p_values      IN VARCHAR2,
    p_conditions  IN VARCHAR2   -- MUST be "col = :bind" style — document this contract
) IS
    sql_query   CLOB;
    v_columns   dbms_sql.varchar2_table;
    v_values    dbms_sql.varchar2_table;
    l_cur       INTEGER;
    l_rows      INTEGER;
BEGIN
    -- Validate table name using DBMS_ASSERT
    DBMS_ASSERT.SIMPLE_SQL_NAME(p_table_name);  -- raises ORA-44003 on invalid name

    SELECT TRIM(regexp_substr(p_columns,'[^,]+',1,LEVEL))
      BULK COLLECT INTO v_columns
      FROM dual
    CONNECT BY regexp_substr(p_columns,'[^,]+',1,LEVEL) IS NOT NULL;

    SELECT TRIM(regexp_substr(p_values,'[^,]+',1,LEVEL))
      BULK COLLECT INTO v_values
      FROM dual
    CONNECT BY regexp_substr(p_values,'[^,]+',1,LEVEL) IS NOT NULL;

    IF v_columns.COUNT != v_values.COUNT THEN
        RAISE_APPLICATION_ERROR(-20001,'Mismatched columns and values count.');
    END IF;

    sql_query := 'UPDATE ' || DBMS_ASSERT.ENQUOTE_NAME(p_table_name, FALSE) || ' SET ';

    FOR i IN 1..v_columns.COUNT LOOP
        -- Validate each column name
        DBMS_ASSERT.SIMPLE_SQL_NAME(TRIM(v_columns(i)));
        sql_query := sql_query
                  || DBMS_ASSERT.ENQUOTE_NAME(TRIM(v_columns(i)), FALSE)
                  || ' = :v' || i;
        IF i < v_columns.COUNT THEN
            sql_query := sql_query || ', ';
        END IF;
    END LOOP;

    -- p_conditions must be a safe expression; document that callers use bind variables.
    -- For now, at minimum reject semicolons to prevent statement stacking.
    IF INSTR(p_conditions, ';') > 0 THEN
        RAISE_APPLICATION_ERROR(-20002, 'Semicolons are not allowed in conditions.');
    END IF;
    sql_query := sql_query || ' WHERE ' || p_conditions;

    -- Use DBMS_SQL for binding values
    l_cur := DBMS_SQL.OPEN_CURSOR;
    DBMS_SQL.PARSE(l_cur, sql_query, DBMS_SQL.NATIVE);
    FOR i IN 1..v_values.COUNT LOOP
        DBMS_SQL.BIND_VARIABLE(l_cur, ':v' || i, v_values(i));
    END LOOP;
    l_rows := DBMS_SQL.EXECUTE(l_cur);
    DBMS_SQL.CLOSE_CURSOR(l_cur);

EXCEPTION
    WHEN OTHERS THEN
        IF DBMS_SQL.IS_OPEN(l_cur) THEN
            DBMS_SQL.CLOSE_CURSOR(l_cur);
        END IF;
        apex_debug.error('DynamicUpdate failed: table=%s err=%s', p_table_name, SQLERRM);
        RAISE;
END DynamicUpdate;
```
**Why better:** Column and table names are validated with `DBMS_ASSERT`; values are bound with bind variables; cursor is properly closed on error.

---

### 2.2 JSON Injection via String Concatenation — RISK: HIGH

**Problem — 9+ functions build JSON by concatenating user-supplied values:**
```sql
-- GET_INBOX_BY_USER (line 432)
p_body => '{"userName": "' || p_user || '"}'

-- GET_PROCEDURE_BY_INSTANCEID (line 380)
p_body => '{"ProcedureInstanceId": ' || P_INSTANCEID || '}'

-- CANCEL_INSTANCE (line 749)
l_BODY := '{"userName": "' || P_USER || '","serialNumber": "' || P_SERAIL_NUMBER || '"}';

-- TASK_UNSHARE (lines 1019-1023) — same pattern
-- GET_OUTBOX_JSON, VIEW_PARTICIPATE_JSON, GET_USER_VIEW_JSON — same pattern
```
If `p_user` contains `"` or `\`, the JSON becomes malformed. If `P_INSTANCEID` contains `} {"admin": true, "x":`, the server receives injected JSON.

**Corrected code (replace all occurrences):**
```sql
-- GOOD: Use APEX_JSON (already available) or JSON_OBJECT_T for all JSON building

-- For GET_INBOX_BY_USER:
DECLARE
    l_obj json_object_t := json_object_t();
BEGIN
    l_obj.put('userName', p_user);
    l_body := l_obj.to_clob;
    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'POST',
        p_body        => l_body
    );
END;

-- For numeric IDs (GET_PROCEDURE_BY_INSTANCEID):
DECLARE
    l_obj json_object_t := json_object_t();
BEGIN
    l_obj.put('ProcedureInstanceId', TO_NUMBER(P_INSTANCEID));  -- validates numeric
    l_body := l_obj.to_clob;
    ...
END;
```
**Why better:** `JSON_OBJECT_T.put()` handles all necessary escaping automatically; `TO_NUMBER()` validates numeric inputs and rejects injection attempts.

---

### 2.3 `GRANT_TABLE_ACCESS` — Incomplete Validation — RISK: HIGH

**Problem (lines 1549–1570):**
```sql
-- p_schema_name is NOT validated:
l_sql := 'GRANT ' || p_privilege || ' ON ' || p_schema_name || '.' || p_table_name || ' TO ' || p_grantee;
-- p_privilege is NOT validated — attacker can pass: "SELECT ON x TO y;--"
```
`p_schema_name` bypasses the regex check. `p_privilege` with a value like `SELECT ON t TO public --` would produce a malicious GRANT.

**Corrected code:**
```sql
PROCEDURE GRANT_TABLE_ACCESS(
    p_schema_name IN VARCHAR2,
    p_table_name  IN VARCHAR2,
    p_grantee     IN VARCHAR2,
    p_privilege   IN VARCHAR2 DEFAULT 'UPDATE'
) IS
    l_sql       VARCHAR2(500);
    l_privilege VARCHAR2(50) := UPPER(TRIM(p_privilege));
    -- Whitelist of valid privileges
    TYPE t_privs IS TABLE OF VARCHAR2(20);
    l_valid_privs t_privs := t_privs('SELECT','INSERT','UPDATE','DELETE','EXECUTE','ALL');
    l_valid BOOLEAN := FALSE;
BEGIN
    -- Validate privilege against whitelist
    FOR i IN 1..l_valid_privs.COUNT LOOP
        IF l_privilege = l_valid_privs(i) THEN l_valid := TRUE; END IF;
    END LOOP;
    IF NOT l_valid THEN
        RAISE_APPLICATION_ERROR(-20003, 'Invalid privilege: ' || p_privilege);
    END IF;

    -- Validate all identifiers
    l_sql := 'GRANT ' || l_privilege || ' ON '
          || DBMS_ASSERT.ENQUOTE_NAME(DBMS_ASSERT.SCHEMA_NAME(UPPER(p_schema_name)), FALSE)
          || '.'
          || DBMS_ASSERT.ENQUOTE_NAME(DBMS_ASSERT.SIMPLE_SQL_NAME(p_table_name), FALSE)
          || ' TO '
          || DBMS_ASSERT.ENQUOTE_NAME(DBMS_ASSERT.SIMPLE_SQL_NAME(p_grantee), FALSE);

    EXECUTE IMMEDIATE l_sql;
END GRANT_TABLE_ACCESS;
```
**Why better:** Privilege is whitelisted; all identifiers validated with `DBMS_ASSERT`.

---

### 2.4 No REST Credential Management — RISK: MEDIUM

**Problem:** All `APEX_WEB_SERVICE.MAKE_REST_REQUEST` calls omit authentication:
```sql
l_resp := apex_web_service.make_rest_request(
    p_url         => l_rest_url,
    p_http_method => 'POST',
    p_body        => l_body
    -- No p_credential_static_id !
);
```
API tokens or HTTP Basic credentials are either absent or would need to be hardcoded in the package.

**Corrected code:**
```sql
-- Define a credential in APEX: Shared Components > Web Credentials
-- Static ID: 'K2_API_CREDENTIAL'

l_resp := apex_web_service.make_rest_request(
    p_url                  => l_rest_url,
    p_http_method          => 'POST',
    p_body                 => l_body,
    p_credential_static_id => 'K2_API_CREDENTIAL'  -- manages tokens/keys securely
);
```
**Why better:** Credentials stored in APEX Credential store are encrypted and manageable via UI without code changes. Avoids hardcoding secrets.

---

### 2.5 `p_dml` Not Validated in `create_Procedure_trigger` — RISK: MEDIUM

**Problem (line 950):**
```sql
':NEW.'||p_dml||'_WF_INSTANCE_ID := MOPA_APEX.K2_PKG_CONFIGURATIONS.START_PROCEDURE_INSTANCE(v_payload);'
```
`p_dml` is used directly inside the dynamically generated trigger body. A value like `I; EXECUTE IMMEDIATE 'DROP TABLE x'` would produce malicious trigger code.

**Corrected code:**
```sql
-- Add at the start of create_Procedure_trigger:
IF UPPER(TRIM(p_dml)) NOT IN ('I','U','D','IU','IUD','UD') THEN
    RAISE_APPLICATION_ERROR(-20003, 'p_dml must be a combination of I, U, D only');
END IF;
-- Then use UPPER(TRIM(p_dml)) throughout
```

---

## 3. Performance

### 3.1 N+1 REST API Calls in `GET_ARCHIVE_INBOX` — RISK: CRITICAL

**Problem (lines 1770–1874):**
```sql
-- Outer loop: fetches all instance IDs
FOR r_inst IN (SELECT ... FROM TABLE(get_col_pipe(...))) LOOP
    -- Inner loop: for EACH instance ID, makes 4 separate REST calls:
    TABLE(K2_PKG_CONFIGURATIONS.GET_FULL_OUTBOX(   -- REST call 1
        K2_PKG_CONFIGURATIONS.GET_ORIGINATOR(...),  -- REST call 2
        p_app))
    TABLE(K2_PKG_CONFIGURATIONS.GET_ASSINEES(...))  -- REST call 3
    TABLE(K2_PKG_CONFIGURATIONS.GET_ACTION_HISTORY(...)) -- REST call 4
END LOOP;
```
With 100 workflow instances this produces **400 REST API calls per page load**. This will time out or severely degrade the application.

**Recommended fix:**
```sql
-- Redesign: Fetch inbox for the user in a single call, then filter.
-- The REST API likely supports filtering server-side; use that.
-- If the external API doesn't support batch queries, cache results in an
-- APEX collection for the session:

PROCEDURE populate_archive_cache(p_user IN VARCHAR2) IS
    l_inbox_json CLOB;
BEGIN
    -- Single call to get ALL relevant data
    APEX_COLLECTION.CREATE_OR_TRUNCATE_COLLECTION('K2_ARCHIVE_CACHE');
    l_inbox_json := GET_OUTBOX_JSON(p_user);
    -- Parse and store in collection — ONE REST call total
    FOR r IN (SELECT * FROM JSON_TABLE(l_inbox_json, '$[*]' COLUMNS (...))) LOOP
        APEX_COLLECTION.ADD_MEMBER(
            p_collection_name => 'K2_ARCHIVE_CACHE',
            p_c001            => r.instanceid,
            ...
        );
    END LOOP;
END;
```
**Why better:** Single REST call replaces N×4 calls. APEX Collections persist for the session, allowing multiple page regions to read from the cache without re-fetching.

---

### 3.2 N+1 Query in `GET_INBOX_F` — RISK: HIGH

**Problem (lines 507–587):**
```sql
CURSOR C_INBOX IS
  SELECT ...,
    NVL(K2_PKG_CONFIGURATIONS.GET_INITIATOR_NAME(J.INITIATOR), J.INITIATOR) AS INITIATOR
    -- ^^^ This calls GET_INITIATOR_NAME for EVERY ROW (SELECT FROM PRODADMIN.EMP_MAIN_INFO)
  FROM JSON_TABLE(...) J;
```
For an inbox with 50 tasks, this executes 50 individual `SELECT FROM EMP_MAIN_INFO` queries.

**Corrected code:**
```sql
-- Bulk-resolve names using a single JOIN:
CURSOR C_INBOX IS
  SELECT J.WORKFLOWNAME, J.INSTANCEID, J.TASKSERIALNUMBER,
         NVL(E.FULL_NAME_A, J.INITIATOR) AS INITIATOR,
         ...
  FROM JSON_TABLE(
         K2_PKG_CONFIGURATIONS.GET_INBOX_BY_USER(P_USER), '$[*]'
         COLUMNS (INITIATOR VARCHAR2(4000) PATH '$.Initiator', ...)
       ) J
  LEFT JOIN PRODADMIN.EMP_MAIN_INFO E
    ON UPPER(E.WINDOWS_USER_NAME) = UPPER(J.INITIATOR);
```
**Why better:** Single JOIN replaces N queries; LEFT JOIN preserves rows where no employee record is found.

---

### 3.3 `GET_ACTION_HISTORY_FULL` — Redundant REST Call per Row — RISK: MEDIUM

**Problem (line 1505):**
```sql
DECODE("Description", 'event task finished',
    K2_PKG_CONFIGURATIONS.GET_EXECUTOR(P_INSTANCEID),  -- REST call for every matching row
    "UserName") AS "UserName"
```
`GET_EXECUTOR` makes a REST API call. If 10 rows have `Description = 'event task finished'`, this triggers **10 identical REST calls**.

**Corrected code:**
```sql
-- Resolve the executor ONCE before the cursor:
FUNCTION GET_ACTION_HISTORY_FULL(P_INSTANCEID IN VARCHAR2) RETURN HISTORY_TAB PIPELINED IS
    CURSOR C_HISTORY IS ...;
    l_executor VARCHAR2(1000);  -- resolved once
BEGIN
    -- Single REST call before the loop
    l_executor := K2_PKG_CONFIGURATIONS.GET_EXECUTOR(P_INSTANCEID);

    FOR H IN C_HISTORY LOOP
        PIPE ROW(HISTORY_ROW_O(
            H."ProcessInstanceID",
            H."Folio",
            CASE WHEN H."Description" = 'event task finished'
                 THEN l_executor ELSE H."UserName" END,
            ...
        ));
    END LOOP;
    RETURN;
END;
```

---

### 3.4 Linear Search in `get_procedure_history` — RISK: LOW

**Problem (lines 1980–2033):**
```sql
-- is_redirected_user and is_seen both use O(n) linear search:
FOR i IN 1 .. l_redirect_users.COUNT LOOP
    IF l_redirect_users(i) = p_name THEN RETURN TRUE; END IF;
END LOOP;
```
`l_redirect_users` is `SYS.ODCIVARCHAR2LIST` — no index lookup.

**Corrected code:**
```sql
-- Use associative arrays (already demonstrated in get_active_assinees):
TYPE t_str_map IS TABLE OF VARCHAR2(1) INDEX BY VARCHAR2(200);
l_redirect_map  t_str_map;
l_seen_map      t_str_map;

-- Adding: l_redirect_map(p_name) := '1';
-- Checking: IF l_redirect_map.EXISTS(p_name) THEN ...
```
**Why better:** O(1) lookup vs O(n); consistent with the approach already used in `get_active_assinees`.

---

## 4. Maintainability

### 4.1 Runtime Bug — `GET_INBOX_BY_USER_2` Uses Wrong Variable — RISK: CRITICAL (BUG)

**Problem (lines 90–147):**
```sql
l_base_url := 'http://devapis.hhoffice.ae/...';  -- assigned
...
l_resp := apex_web_service.make_rest_request(
    p_url => l_rest_url,  -- BUG: l_rest_url is NEVER assigned, always NULL
    ...
);
```
`l_rest_url` is declared (line 94) and used in the API call (line 116), but only `l_base_url` is assigned (line 98). The function always calls a NULL URL, which raises an error or returns no data.

**Additionally:** The URL uses `http://` (not HTTPS) and points to a hardcoded dev endpoint — both are unacceptable in production.

**Corrected code:**
```sql
FUNCTION get_inbox_by_user_2(p_user IN VARCHAR2) RETURN CLOB IS
    l_rest_url  VARCHAR2(32767);
    l_body      CLOB;
    l_resp      CLOB;
    l_obj       json_object_t := json_object_t();
BEGIN
    -- Use centralized URL resolution (no hardcoding)
    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/GetInboxByUser';

    l_obj.put('userName', p_user);
    l_body := l_obj.to_clob;
    ...
END;
```

---

### 4.2 Duplicate Procedures — RISK: MEDIUM

**Problem:** `DynamicUpdate` (lines 1372–1420) and `TABLE_UPDATE` (lines 2415–2463) are **byte-for-byte identical** in logic.

**Fix:** Remove `TABLE_UPDATE` from both spec and body. Update all callers to use `DynamicUpdate`. Or, if `TABLE_UPDATE` is the intended canonical name, remove `DynamicUpdate`.

---

### 4.3 Dead Code — RISK: LOW

The following items are declared but never used:

| Item | Location | Issue |
|------|----------|-------|
| `G_WF_NAME` | Package spec line 2 | Declared, never read or written |
| `get_wf_link_cached()` | Body lines 8–29 | Implemented but never called |
| `l_count INTEGER` | `DynamicUpdate`, `TABLE_UPDATE` | Declared, never used |
| `DEPRECATED_K2_CONFIGURATIONS` | Line 1591 | Table name suggests it should be removed |
| `l_base_url` in `GET_INBOX_BY_USER_2` | Line 93 | Assigned but wrong variable used |

---

### 4.4 Inconsistent & Misleading Error Handling — RISK: MEDIUM

**Problems:**

1. Magic return codes with no documented contract:
```sql
-- START_PROCEDURE_INSTANCE:
IF apex_web_service.g_status_code = '200' THEN RETURN TO_CHAR(l_resp);
ELSE RETURN TO_CHAR('0');  -- what does '0' mean?
END IF;
EXCEPTION WHEN OTHERS THEN RETURN '1';  -- what does '1' mean?
```

2. Wrong function name in exception messages:
```sql
-- SET_USER_OUT_OFFICE exception handler (line 1364) says:
APEX_DEBUG.LOG_MESSAGE(p_message => 'K2_PKG_CONFIGURATIONS.SET_USER_IN_OFFICE ...');
-- Should say SET_USER_OUT_OFFICE

-- TASK_UNSHARE exception handler (line 1050) says:
APEX_DEBUG.LOG_MESSAGE(p_message => 'K2_PKG_CONFIGURATIONS.TASK_SHARE ...');
-- Should say TASK_UNSHARE
```

3. Silent error suppression in `GET_ASSINEES_USERS` and `GET_ASSINEES_NAMES`:
```sql
EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN '';
    WHEN OTHERS THEN RETURN '';  -- All exceptions silently swallowed
```

**Corrected approach:**
```sql
-- Define a standard result type or use output parameters consistently
-- For REST-calling functions, return a structured response:
TYPE t_api_result IS RECORD (
    status_code  PLS_INTEGER,
    response     CLOB,
    error_msg    VARCHAR2(4000)
);

-- Or at minimum use consistent, documented return codes:
-- NULL = not called yet, positive JSON = success, raise_application_error for failure

-- Log with correct context:
EXCEPTION WHEN OTHERS THEN
    apex_debug.error(
        p_message => '%s failed: user=%s err=%s',
        p0        => $$PLSQL_UNIT || '.' || 'TASK_UNSHARE',
        p1        => P_CURRENT_USERNAME,
        p2        => SQLERRM
    );
    RAISE;
```

---

### 4.5 Naming Convention Issues — RISK: LOW

| Issue | Example | Fix |
|-------|---------|-----|
| Misspelled parameter name | `P_SERAIL_NUMBER` (×6) | `P_SERIAL_NUMBER` |
| Misspelled function/type name | `GET_ASSINEES`, `ASSINEE_TAB`, `ASSINEE_ROW_O` | `GET_ASSIGNEES`, `ASSIGNEE_TAB` |
| Mixed case in identifiers | Some are `ALL_CAPS`, others are `Mixed_Case` | Standardize to `snake_case` or `UPPER_CASE` |
| HTTP status as string | `IF apex_web_service.g_status_code = '200'` | `IF apex_web_service.g_status_code = 200` (`g_status_code` is `PLS_INTEGER`) |

---

### 4.6 Hardcoded Schema Names — RISK: MEDIUM

Multiple places reference schema names that should be configurable:

```sql
-- Line 494:
FROM PRODADMIN.EMP_MAIN_INFO

-- Lines 1477, 1485:
INNER JOIN AMSADMIN.USERS U

-- Lines 2479, 2498, 2509:
INSERT INTO mopa_apex.k2_procedure_configurations

-- Line 950 (generated trigger body):
':NEW.'||p_dml||'_WF_INSTANCE_ID := MOPA_APEX.K2_PKG_CONFIGURATIONS.START_PROCEDURE_INSTANCE...'
```

**Fix:** Create a constants package or read schema names from a configuration table:
```sql
-- In a separate package K2_CONSTANTS:
C_MAIN_SCHEMA    CONSTANT VARCHAR2(30) := 'MOPA_APEX';
C_HR_SCHEMA      CONSTANT VARCHAR2(30) := 'PRODADMIN';
C_USERS_SCHEMA   CONSTANT VARCHAR2(30) := 'AMSADMIN';
```

---

## 5. APEX Integration

### 5.1 Missing HTTP Status Checks in Several Functions — RISK: MEDIUM

Functions like `GET_INBOX_BY_USER`, `GET_ACTION_HISTORY_JSON`, `GET_OUTBOX_JSON`, and `GET_PROCEDURE_BY_INSTANCEID` return the raw response without checking whether the REST call succeeded. If the API returns HTTP 500, the function returns error JSON to APEX as if it were valid data.

**Corrected code (apply to all raw JSON-returning functions):**
```sql
l_resp := apex_web_service.make_rest_request(
    p_url         => l_rest_url,
    p_http_method => 'POST',
    p_body        => l_body
);

IF apex_web_service.g_status_code NOT BETWEEN 200 AND 299 THEN
    apex_debug.error(
        p_message => '%s failed. HTTP %s - %s. URL: %s',
        p0        => $$PLSQL_UNIT || '.GET_INBOX_BY_USER',
        p1        => apex_web_service.g_status_code,
        p2        => apex_web_service.g_reason_phrase,
        p3        => l_rest_url
    );
    RAISE_APPLICATION_ERROR(-20010,
        'Workflow service error: HTTP ' || apex_web_service.g_status_code);
END IF;

RETURN l_resp;
```

---

### 5.2 No Pagination Support — RISK: MEDIUM

All inbox/outbox/history functions retrieve the full dataset from the API and from pipelined functions. APEX Interactive Reports can handle their own pagination, but the underlying REST API call still fetches all records. If a user has 500 inbox items, 500 items are transferred and parsed.

**Recommendation:**
```sql
-- Add optional pagination parameters and pass them to the API if supported:
FUNCTION GET_INBOX(
    P_USER           IN VARCHAR2 DEFAULT V('APP_USER'),
    P_APPLICATION_ID IN NUMBER   DEFAULT V('APP_ID'),
    P_PAGE_NUMBER    IN NUMBER   DEFAULT 1,
    P_PAGE_SIZE      IN NUMBER   DEFAULT 50
) RETURN INBOX_TAB PIPELINED IS
```

---

### 5.3 Use APEX Session Cache for Repeated Calls — RECOMMENDATION

Several functions (`GET_INBOX_BY_USER`, `GET_OUTBOX_JSON`) are called multiple times per page load by different regions/functions. Using APEX Collections to cache within a session avoids redundant REST calls:

```sql
FUNCTION GET_INBOX_BY_USER(p_user IN VARCHAR2) RETURN CLOB IS
    l_cache_name  VARCHAR2(50) := 'K2_INBOX_' || UPPER(p_user);
    l_resp        CLOB;
BEGIN
    -- Check session cache first
    IF APEX_COLLECTION.COLLECTION_EXISTS(l_cache_name) THEN
        SELECT c001 INTO l_resp FROM apex_collections
         WHERE collection_name = l_cache_name AND seq_id = 1;
        RETURN l_resp;
    END IF;

    -- Fetch from API
    l_resp := ... (REST call) ...;

    -- Store in session cache (cleared automatically at session end)
    APEX_COLLECTION.CREATE_COLLECTION(l_cache_name);
    APEX_COLLECTION.ADD_MEMBER(p_collection_name => l_cache_name, p_c001 => l_resp);

    RETURN l_resp;
END;
```

---

## 6. Code Quality

### 6.1 `ql()` Misused on Numeric Value — RISK: LOW

**Problem (line 948):**
```sql
'      ''procedureId''  VALUE ' || ql(p_ProcedureID) || CHR(10)
```
`ql()` wraps its argument in single quotes, making the numeric `p_ProcedureID` into a string literal `'123'` in the generated trigger. This sends a string to an API that likely expects a number.

**Fix:**
```sql
-- For numeric values, no quoting needed in JSON_OBJECT VALUE clause:
'      ''procedureId'' VALUE ' || TO_CHAR(p_ProcedureID) || CHR(10)
-- TO_CHAR ensures no implicit conversion surprises
```

---

### 6.2 Transaction Handling in `K2_PROC_CFG` — RISK: LOW

`K2_PROC_CFG` performs INSERT/UPDATE/DELETE on `k2_procedure_configurations` without any exception handler. If the procedure is called from an APEX process that subsequently fails, Oracle's rollback will undo the change — which is correct behavior. However, without an exception handler the error propagates opaquely.

```sql
-- Add explicit exception handling:
EXCEPTION
    WHEN DUP_VAL_ON_INDEX THEN
        RAISE_APPLICATION_ERROR(-20004,
            'Procedure ID ' || p_procedureid || ' already configured for app ' || p_application_id);
    WHEN OTHERS THEN
        apex_debug.error('K2_PROC_CFG failed: action=%s proc=%s err=%s',
            p_action, p_procedureid, SQLERRM);
        RAISE;
```

---

### 6.3 `PRAGMA UDF` Applied Inconsistently — RISK: LOW

`PRAGMA UDF` (User-Defined Function in SQL) is applied to `GET_EXECUTOR` and `GET_ASSINEES_JSON` but not to the many other functions used in SQL context (e.g., `GET_INBOX_BY_USER` called from `JSON_TABLE`). Either apply consistently to all SQL-callable functions or rely on Oracle 12c+'s automatic SQL optimization.

---

## 7. Summary of All Issues

| # | Severity | Category | Issue |
|---|----------|----------|-------|
| 1 | 🔴 Critical | Security | `DynamicUpdate`/`TABLE_UPDATE`: SQL Injection via `p_conditions` and `p_table_name` |
| 2 | 🔴 Critical | Security | JSON Injection in 9+ functions via string concatenation |
| 3 | 🔴 Critical | APEX | `RESULT_CACHE` on REST-calling `GET_PROCEDURES_BY_USER` |
| 4 | 🔴 Critical | Bug | `GET_INBOX_BY_USER_2`: `l_rest_url` is NULL (l_base_url assigned instead) |
| 5 | 🔴 Critical | Performance | `GET_ARCHIVE_INBOX`: N×4 REST API calls per instance |
| 6 | 🟠 High | Security | `GRANT_TABLE_ACCESS`: `p_privilege` and `p_schema_name` not validated |
| 7 | 🟠 High | Security | No REST credential management — missing `p_credential_static_id` |
| 8 | 🟠 High | Performance | N+1 query: `GET_INITIATOR_NAME` called per row in `GET_INBOX_F` |
| 9 | 🟠 High | Performance | `GET_ACTION_HISTORY_FULL`: `GET_EXECUTOR` (REST call) per matching row |
| 10 | 🟠 High | Security | `p_dml` not validated in `create_Procedure_trigger` |
| 11 | 🟡 Medium | APEX | `V()` defaults fail outside APEX context |
| 12 | 🟡 Medium | Maintainability | `DynamicUpdate` and `TABLE_UPDATE` are exact duplicates |
| 13 | 🟡 Medium | Maintainability | Wrong function names in exception log messages |
| 14 | 🟡 Medium | Maintainability | Magic return codes '0'/'1' — no documented error contract |
| 15 | 🟡 Medium | Maintainability | Hardcoded schema names throughout |
| 16 | 🟡 Medium | APEX | Missing HTTP status checks in raw JSON-returning functions |
| 17 | 🟡 Medium | APEX | No pagination — full dataset fetched on every call |
| 18 | 🟡 Medium | APEX | Mutable public package globals in connection-pooled environment |
| 19 | 🟡 Medium | Security | Hardcoded `http://` dev URL in `GET_INBOX_BY_USER_2` |
| 20 | 🟢 Low | Maintainability | `G_WF_NAME`, `get_wf_link_cached`, `l_count` — unused dead code |
| 21 | 🟢 Low | Maintainability | Typos: `P_SERAIL_NUMBER`, `ASSINEE`, "Invaled" in log messages |
| 22 | 🟢 Low | Code Quality | `g_status_code` compared as string `'200'` instead of integer `200` |
| 23 | 🟢 Low | Code Quality | `ql()` wraps numeric `p_ProcedureID` in single quotes |
| 24 | 🟢 Low | Performance | Linear array search in `get_procedure_history` — use associative arrays |

---

## 8. Final Evaluation

| Dimension | Score | Justification |
|-----------|-------|---------------|
| **Security** | **3 / 10** | Two critical injection vulnerabilities (SQL + JSON), inadequate input validation on GRANT, no credential management, hardcoded HTTP URL |
| **Performance** | **4 / 10** | N×4 REST calls in archive function, N+1 DB queries in inbox, redundant REST calls in history, no caching strategy |
| **Maintainability** | **5 / 10** | Duplicated procedures, dead code, misspelled identifiers, wrong error messages, hardcoded schemas, inconsistent error contract |
| **APEX Readiness** | **5 / 10** | Good use of APEX_WEB_SERVICE and APEX_DEBUG; broken by RESULT_CACHE on REST function, missing credential management, no pagination, session-context risks |

### Priority Action Plan

1. **Immediate (before any production deployment):**
   - Fix `GET_INBOX_BY_USER_2` (`l_rest_url` bug)
   - Remove `RESULT_CACHE` from `GET_PROCEDURES_BY_USER`
   - Replace all string-concatenated JSON with `JSON_OBJECT_T`
   - Add `DBMS_ASSERT` validation and bind variables to `DynamicUpdate`/`TABLE_UPDATE`
   - Validate `p_privilege` and `p_schema_name` in `GRANT_TABLE_ACCESS`

2. **Short-term (sprint):**
   - Add `p_credential_static_id` to all REST calls
   - Redesign `GET_ARCHIVE_INBOX` to eliminate nested REST calls
   - Fix N+1 in `GET_INBOX_F`
   - Remove `TABLE_UPDATE` duplicate
   - Replace HTTP with HTTPS; remove hardcoded URLs

3. **Medium-term (refactor):**
   - Replace public `G_WF_LINK`/`G_WF_NAME` with private `get_wf_link_cached`
   - Standardize error handling — replace magic codes with exceptions
   - Add pagination parameters
   - Extract hardcoded schema names to a constants package
   - Fix all typos in identifiers and log messages
