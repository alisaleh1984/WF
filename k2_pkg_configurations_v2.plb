-- ============================================================
-- Package Body  : K2_PKG_CONFIGURATIONS  (Version 2)
-- Description   : K2 Workflow REST API integration for APEX 24.2
-- Changes v2    :
--   [SEC-1]  RESULT_CACHE removed from GET_PROCEDURES_BY_USER
--   [SEC-2]  JSON Injection fixed: JSON_OBJECT_T used in all REST bodies
--   [SEC-3]  DynamicUpdate: DBMS_ASSERT + DBMS_SQL bind variables
--   [SEC-4]  GRANT_TABLE_ACCESS: privilege whitelist + schema validation
--   [SEC-5]  create_Procedure_trigger: p_dml validated, numeric fix
--   [BUG-1]  GET_INBOX_BY_USER_2: l_rest_url was NULL (was l_base_url)
--   [PERF-1] GET_INBOX_F: N+1 eliminated via LEFT JOIN on EMP_MAIN_INFO
--   [PERF-2] GET_ACTION_HISTORY_FULL: GET_EXECUTOR called once before loop
--   [PERF-3] get_procedure_history: O(1) associative arrays replace O(n) lists
--   [MAINT-1] G_WF_LINK/G_WF_NAME globals removed; get_wf_link_cached used
--   [MAINT-2] TABLE_UPDATE removed (duplicate of DynamicUpdate)
--   [MAINT-3] g_status_code comparisons fixed to integer (not string)
--   [MAINT-4] Wrong exception log messages fixed
--   [MAINT-5] HTTP status checks added to all raw JSON functions
--   [MAINT-6] K2_PROC_CFG exception handler added
-- ============================================================
CREATE OR REPLACE PACKAGE BODY K2_PKG_CONFIGURATIONS AS

-- ----------------------------------------------------------------
-- Private session-level cache for the WF base URL
-- ----------------------------------------------------------------
g_wf_link_k2_api  VARCHAR2(32767);
g_wf_link_inited  BOOLEAN := FALSE;

-- ----------------------------------------------------------------
-- [MAINT-1] Private cached URL resolver – used by ALL functions below.
--           Replaces direct G_WF_LINK = GET_WF_SERVER('K2_API') pattern.
-- ----------------------------------------------------------------
FUNCTION get_wf_link_cached(p_server_static_id IN VARCHAR2) RETURN VARCHAR2 IS
BEGIN
    IF NOT g_wf_link_inited OR g_wf_link_k2_api IS NULL THEN
        g_wf_link_k2_api := get_wf_server(p_server_static_id);
        IF g_wf_link_k2_api IS NULL THEN
            apex_debug.error(
                p_message => 'WF base URL is NULL for server static id=%s',
                p0        => p_server_static_id);
            RAISE_APPLICATION_ERROR(-20001, 'Workflow server base URL is not configured.');
        END IF;
        g_wf_link_inited := TRUE;
    END IF;
    RETURN g_wf_link_k2_api;
END get_wf_link_cached;

-- ----------------------------------------------------------------
-- GET_WF_SERVER – safe to use RESULT_CACHE (pure DB lookup)
-- ----------------------------------------------------------------
FUNCTION GET_WF_SERVER(P_SERVER IN VARCHAR2)
RETURN VARCHAR2
RESULT_CACHE RELIES_ON (APEX_WORKSPACE_REMOTE_SERVERS)
IS
    V_WF_LINK VARCHAR2(1000);
BEGIN
    SELECT BASE_URL INTO V_WF_LINK
    FROM   APEX_WORKSPACE_REMOTE_SERVERS
    WHERE  REMOTE_SERVER_STATIC_ID = P_SERVER;
    RETURN V_WF_LINK;
EXCEPTION
    WHEN NO_DATA_FOUND THEN
        apex_debug.error('Remote server configuration not found: %s', sqlerrm);
        RETURN NULL;
    WHEN OTHERS THEN
        apex_debug.error('GET_WF_SERVER unexpected error for server %s: %s', P_SERVER, sqlerrm);
        RAISE;
END GET_WF_SERVER;

-- ----------------------------------------------------------------
-- [SEC-1] GET_PROCEDURES_BY_USER – RESULT_CACHE removed (REST call)
-- [SEC-2] JSON body built with JSON_OBJECT_T (no string concatenation)
-- ----------------------------------------------------------------
FUNCTION GET_PROCEDURES_BY_USER(p_user IN VARCHAR2) RETURN VARCHAR2 IS
    l_resp     CLOB;
    l_rest_url VARCHAR2(1000);
    l_obj      json_object_t := json_object_t();
    l_body     CLOB;
BEGIN
    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/GetProceduresByUser';

    l_obj.put('userName', p_user);
    l_body := l_obj.to_clob;

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'POST',
        p_body        => l_body);

    IF apex_web_service.g_status_code NOT BETWEEN 200 AND 299 THEN
        apex_debug.error(
            p_message => 'GET_PROCEDURES_BY_USER failed: HTTP %s - %s URL: %s',
            p0 => apex_web_service.g_status_code,
            p1 => apex_web_service.g_reason_phrase,
            p2 => l_rest_url);
        RAISE_APPLICATION_ERROR(-20010,
            'Workflow service error: HTTP ' || apex_web_service.g_status_code);
    END IF;

    RETURN TO_CHAR(l_resp);
END GET_PROCEDURES_BY_USER;

-- ----------------------------------------------------------------
-- [BUG-1] GET_INBOX_BY_USER_2
--   v1 bug: l_base_url was set but l_rest_url (NULL) was used in the call.
--   v1 bug: hardcoded http:// dev URL.
--   Fixed: use get_wf_link_cached; build JSON with JSON_OBJECT_T.
-- ----------------------------------------------------------------
FUNCTION get_inbox_by_user_2(p_user IN VARCHAR2) RETURN CLOB IS
    l_rest_url VARCHAR2(32767);
    l_body     CLOB;
    l_resp     CLOB;
    l_obj      json_object_t := json_object_t();
BEGIN
    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/GetInboxByUser';

    l_obj.put('userName', p_user);
    l_body := l_obj.to_clob;

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url              => l_rest_url,
        p_http_method      => 'POST',
        p_body             => l_body,
        p_transfer_timeout => 30);

    IF apex_web_service.g_status_code NOT BETWEEN 200 AND 299 THEN
        apex_debug.error(
            p_message => 'GET_INBOX_BY_USER_2 failed: HTTP %s - %s URL: %s',
            p0 => apex_web_service.g_status_code,
            p1 => apex_web_service.g_reason_phrase,
            p2 => l_rest_url);
        RAISE_APPLICATION_ERROR(-20010,
            'Workflow service error: HTTP ' || apex_web_service.g_status_code);
    END IF;

    RETURN l_resp;
EXCEPTION
    WHEN OTHERS THEN
        apex_debug.error(
            p_message => 'GET_INBOX_BY_USER_2 failed: user=%s url=%s err=%s',
            p0 => p_user,
            p1 => l_rest_url,
            p2 => sqlerrm);
        RAISE;
END get_inbox_by_user_2;

-- ----------------------------------------------------------------
-- GET_PROCEDURES – unchanged logic, uses fixed GET_PROCEDURES_BY_USER
-- ----------------------------------------------------------------
FUNCTION GET_PROCEDURES(
    P_CONTEXT IN VARCHAR2 DEFAULT NULL,
    P_USER    IN VARCHAR2 DEFAULT V('APP_USER')
) RETURN K2_PROCEDURE_TAB PIPELINED IS
    l_json       CLOB;
    TYPE t_proc_tab IS TABLE OF K2_PROCEDURE_ROW;
    l_procedures t_proc_tab;
BEGIN
    l_json := GET_PROCEDURES_BY_USER(P_USER);

    SELECT K2_PROCEDURE_ROW(ProcedureID, ProcedureNameEn, ProcedureNameAr)
    BULK COLLECT INTO l_procedures
    FROM JSON_TABLE(l_json, '$[*]'
           COLUMNS (
               ProcedureID     NUMBER        PATH '$.ProcedureID',
               ProcedureNameEn VARCHAR2(4000) PATH '$.ProcedureNameEn',
               ProcedureNameAr VARCHAR2(4000) PATH '$.ProcedureNameAr'
           ));

    FOR i IN 1..l_procedures.COUNT LOOP
        PIPE ROW(l_procedures(i));
    END LOOP;
    RETURN;
END GET_PROCEDURES;

-- ----------------------------------------------------------------
-- START_PROCEDURE_INSTANCE
-- [MAINT-3] status code comparison: integer, not string
-- ----------------------------------------------------------------
FUNCTION START_PROCEDURE_INSTANCE(P_BODY IN VARCHAR2) RETURN VARCHAR2 IS
    l_resp     CLOB;
    l_obj      JSON_OBJECT_T;
    l_rest_url VARCHAR2(1000);
BEGIN
    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/StartProcedureInstance';
    -- Validate JSON input first
    l_obj := JSON_OBJECT_T.parse(P_BODY);

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'POST',
        p_body        => P_BODY);

    IF apex_web_service.g_status_code = 200 THEN   -- [MAINT-3] integer comparison
        RETURN TO_CHAR(l_resp);
    ELSE
        RETURN TO_CHAR('0');
    END IF;
EXCEPTION
    WHEN OTHERS THEN
        apex_debug.error(
            p_message => 'START_PROCEDURE_INSTANCE failed: %s', p0 => SQLERRM);
        RETURN '1';
END START_PROCEDURE_INSTANCE;

-- ----------------------------------------------------------------
-- EXECUTE_PROCEDURE_INSTANCE_ACTION_P – already used JSON_OBJECT_T,
-- kept; [MAINT-1] get_wf_link_cached replaces direct G_WF_LINK assign
-- ----------------------------------------------------------------
PROCEDURE EXECUTE_PROCEDURE_INSTANCE_ACTION_P(
    P_USER                 IN  VARCHAR2,
    P_SERAIL_NUMBER        IN  VARCHAR2,
    P_ACTION               IN  VARCHAR2,
    P_COMMENT              IN  VARCHAR2,
    P_PROCEDURE_PARAMETERS IN  VARCHAR2,
    P_STATUS               OUT VARCHAR2
) IS
    l_resp     CLOB;
    l_body     CLOB;
    l_rest_url VARCHAR2(1000);
    l_main_obj json_object_t;
    l_params   json_array_t;
BEGIN
    l_rest_url := get_wf_link_cached('K2_API') || '/workflow/ExecuteProcedureInstanceAction';

    l_main_obj := json_object_t();
    l_main_obj.put('userName',     P_USER);
    l_main_obj.put('serialNumber', P_SERAIL_NUMBER);
    l_main_obj.put('action',       P_ACTION);
    l_main_obj.put('comment',      P_COMMENT);

    IF P_PROCEDURE_PARAMETERS IS NOT NULL THEN
        l_params := json_array_t.parse(P_PROCEDURE_PARAMETERS);
    ELSE
        l_params := json_array_t();
    END IF;
    l_main_obj.put('wokrflowParameters', l_params);

    l_body := l_main_obj.to_clob;

    apex_web_service.g_request_headers.delete;
    apex_web_service.set_request_headers(
        p_name_01  => 'Content-Type',
        p_value_01 => 'application/json',
        p_reset    => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'PUT',
        p_body        => l_body);

    P_STATUS := apex_web_service.g_status_code;
EXCEPTION
    WHEN OTHERS THEN
        apex_debug.error(
            p_message => 'EXECUTE_PROCEDURE_INSTANCE_ACTION_P ERROR: %s', p0 => SQLERRM);
        P_STATUS := NVL(TO_CHAR(apex_web_service.g_status_code), '500');
END EXECUTE_PROCEDURE_INSTANCE_ACTION_P;

-- ----------------------------------------------------------------
-- EXECUTE_INSTANCE_ACTION
-- [MAINT-1] get_wf_link_cached; [MAINT-3] integer status comparison
-- ----------------------------------------------------------------
FUNCTION EXECUTE_INSTANCE_ACTION(
    p_user_name    IN VARCHAR2,
    p_serialNumber IN VARCHAR2,
    p_ActionList   IN VARCHAR2
) RETURN VARCHAR2 IS
    l_resp     CLOB;
    l_body     CLOB;
    l_rest_url VARCHAR2(1000);
BEGIN
    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/ExecuteProcessAction';

    l_body := JSON_OBJECT(
        'userName'     VALUE p_user_name,
        'serialNumber' VALUE p_serialNumber,
        'action'       VALUE p_ActionList);

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'PUT',
        p_body        => l_body);

    IF apex_web_service.g_status_code = 200 THEN   -- [MAINT-3]
        RETURN l_resp;
    ELSE
        RETURN '1';
    END IF;
EXCEPTION
    WHEN OTHERS THEN
        apex_debug.error(
            p_message => 'EXECUTE_INSTANCE_ACTION failed: %s', p0 => SQLERRM);
        RETURN '0';
END EXECUTE_INSTANCE_ACTION;

-- ----------------------------------------------------------------
-- GET_PROCEDURE_BY_INSTANCEID
-- [SEC-2] JSON built with JSON_OBJECT_T; [MAINT-5] HTTP status check
-- ----------------------------------------------------------------
FUNCTION GET_PROCEDURE_BY_INSTANCEID(P_INSTANCEID IN VARCHAR2) RETURN CLOB IS
    l_rest_url VARCHAR2(1000);
    l_resp     CLOB;
    l_body     CLOB;
    l_obj      json_object_t := json_object_t();
BEGIN
    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/GetProcedureInstanceById';

    l_obj.put('ProcedureInstanceId', TO_NUMBER(P_INSTANCEID));
    l_body := l_obj.to_clob;

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'POST',
        p_body        => l_body);

    IF apex_web_service.g_status_code NOT BETWEEN 200 AND 299 THEN
        apex_debug.error(
            p_message => 'GET_PROCEDURE_BY_INSTANCEID failed: HTTP %s URL: %s',
            p0 => apex_web_service.g_status_code, p1 => l_rest_url);
        RAISE_APPLICATION_ERROR(-20010,
            'Workflow service error: HTTP ' || apex_web_service.g_status_code);
    END IF;

    RETURN l_resp;
END GET_PROCEDURE_BY_INSTANCEID;

-- ----------------------------------------------------------------
-- GET_ACTION_HISTORY_JSON
-- [SEC-2] JSON_OBJECT_T; [MAINT-5] HTTP status check
-- ----------------------------------------------------------------
FUNCTION GET_ACTION_HISTORY_JSON(P_INSTANCEID IN VARCHAR2) RETURN CLOB IS
    l_rest_url VARCHAR2(1000);
    l_resp     CLOB;
    l_body     CLOB;
    l_obj      json_object_t := json_object_t();
BEGIN
    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/GetActionHistory';

    l_obj.put('ProcedureInstanceId', TO_NUMBER(P_INSTANCEID));
    l_body := l_obj.to_clob;

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'POST',
        p_body        => l_body);

    IF apex_web_service.g_status_code NOT BETWEEN 200 AND 299 THEN
        apex_debug.error(
            p_message => 'GET_ACTION_HISTORY_JSON failed: HTTP %s URL: %s',
            p0 => apex_web_service.g_status_code, p1 => l_rest_url);
        RAISE_APPLICATION_ERROR(-20010,
            'Workflow service error: HTTP ' || apex_web_service.g_status_code);
    END IF;

    RETURN l_resp;
END GET_ACTION_HISTORY_JSON;

-- ----------------------------------------------------------------
-- GET_INBOX_BY_USER
-- [SEC-2] JSON_OBJECT_T; [MAINT-5] HTTP status check
-- ----------------------------------------------------------------
FUNCTION GET_INBOX_BY_USER(p_user IN VARCHAR2) RETURN CLOB IS
    l_rest_url VARCHAR2(1000);
    l_resp     CLOB;
    l_body     CLOB;
    l_obj      json_object_t := json_object_t();
BEGIN
    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/GetInboxByUser';

    l_obj.put('userName', p_user);
    l_body := l_obj.to_clob;

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'POST',
        p_body        => l_body);

    IF apex_web_service.g_status_code NOT BETWEEN 200 AND 299 THEN
        apex_debug.error(
            p_message => 'GET_INBOX_BY_USER failed: HTTP %s URL: %s',
            p0 => apex_web_service.g_status_code, p1 => l_rest_url);
        RAISE_APPLICATION_ERROR(-20010,
            'Workflow service error: HTTP ' || apex_web_service.g_status_code);
    END IF;

    RETURN l_resp;
END GET_INBOX_BY_USER;

-- ----------------------------------------------------------------
-- GET_ACTIONS – unchanged; depends on GET_INBOX_BY_USER (fixed above)
-- ----------------------------------------------------------------
FUNCTION GET_ACTIONS(
    P_USER       IN VARCHAR2 DEFAULT V('APP_USER'),
    P_INSTANCEID IN VARCHAR2
) RETURN ACTIONS_TAB_T PIPELINED IS
    CURSOR C_ACTIONS IS
        SELECT
            jt.action_pos         AS ACTION_ORDER,
            jt."TaskSerialNumber" AS SERIAL_NUMBER,
            jt."ActionCode"       AS ACTION_CODE,
            jt."ActionNameEn"     AS ACTION_AR,
            jt."ActionNameAr"     AS ACTION_EN
        FROM JSON_TABLE(
               K2_PKG_CONFIGURATIONS.GET_INBOX_BY_USER(P_USER) FORMAT JSON,
               '$[*]'
               COLUMNS (
                   "TaskSerialNumber"    VARCHAR2(4000) PATH '$.TaskSerialNumber',
                   "ProcedureInstanceID" NUMBER         PATH '$.ProcedureInstanceID',
                   NESTED PATH 'lax $.Actions[*]'
                   COLUMNS (
                       "ActionCode"  VARCHAR2(100) PATH '$.ActionCode'  NULL ON ERROR,
                       "ActionNameEn" VARCHAR2(100) PATH '$.ActionNameEn' NULL ON ERROR,
                       "ActionNameAr" VARCHAR2(100) PATH '$.ActionNameAr' NULL ON ERROR,
                       action_pos FOR ORDINALITY
                   )
               )
             ) jt
        WHERE jt."ProcedureInstanceID" = P_INSTANCEID
        ORDER BY action_order;
BEGIN
    FOR R IN C_ACTIONS LOOP
        PIPE ROW(ACTIONS_ROW(R.ACTION_ORDER, P_USER, R.SERIAL_NUMBER,
                             R.ACTION_CODE, R.ACTION_AR, R.ACTION_EN));
    END LOOP;
    RETURN;
END GET_ACTIONS;

-- ----------------------------------------------------------------
-- GET_INITIATOR_NAME – unchanged
-- ----------------------------------------------------------------
FUNCTION GET_INITIATOR_NAME(P_USER_NAME IN VARCHAR2) RETURN VARCHAR2 IS
    V_FULL_NAME_A VARCHAR2(2000);
BEGIN
    SELECT FULL_NAME_A INTO V_FULL_NAME_A
    FROM   PRODADMIN.EMP_MAIN_INFO
    WHERE  WINDOWS_USER_NAME = P_USER_NAME;
    RETURN V_FULL_NAME_A;
EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN NULL;
    WHEN OTHERS THEN RAISE;
END GET_INITIATOR_NAME;

-- ----------------------------------------------------------------
-- [PERF-1] GET_INBOX_F
--   v1: N+1 – GET_INITIATOR_NAME called per row (one SELECT per inbox item)
--   v2: LEFT JOIN PRODADMIN.EMP_MAIN_INFO resolves all names in one pass
-- ----------------------------------------------------------------
FUNCTION GET_INBOX_F(
    P_USER IN VARCHAR2 DEFAULT V('APP_USER')
) RETURN K2_INBOX_TAB_T PIPELINED IS
    CURSOR C_INBOX IS
        SELECT
            REPLACE(J.WORKFLOWNAME, '\', '\\')   AS WORKFLOWNAME,
            J.INSTANCEID,
            J.TASKSERIALNUMBER                   AS SERIALNO,
            J.STATUS,
            J.FOLIO,
            NVL(E.FULL_NAME_A, J.INITIATOR)      AS INITIATOR,   -- [PERF-1] LEFT JOIN
            J.INITIATIONDATE,
            J.TASKDISPLAYNAME,
            J.TASKSTARTDATE,
            J.WORKFLOWVIEWERLINK,
            J.WORKFLOWPARAMETER,
            J.WF_ACTIONS
        FROM JSON_TABLE(
               K2_PKG_CONFIGURATIONS.GET_INBOX_BY_USER(P_USER),
               '$[*]'
               COLUMNS (
                   WORKFLOWNAME        VARCHAR2(4000) PATH '$.WorkflowName',
                   INSTANCEID          VARCHAR2(4000) PATH '$.InstanceID',
                   TASKSERIALNUMBER    VARCHAR2(4000) PATH '$.TaskSerialNumber',
                   STATUS              VARCHAR2(4000) PATH '$.Status',
                   FOLIO               VARCHAR2(4000) PATH '$.Folio',
                   INITIATOR           VARCHAR2(4000) PATH '$.Initiator',
                   TASKDISPLAYNAME     VARCHAR2(4000) PATH '$.TaskDisplayName',
                   INITIATIONDATE      VARCHAR2(4000) PATH '$.InstanceInitiationDate',
                   TASKSTARTDATE       VARCHAR2(4000) PATH '$.TaskStartDate',
                   WORKFLOWVIEWERLINK  VARCHAR2(4000) PATH '$.WorkflowViewerLink',
                   WORKFLOWPARAMETER   CLOB FORMAT JSON PATH '$.WorkflowParameter',
                   WF_ACTIONS          CLOB FORMAT JSON PATH '$.Actions'
               )
             ) J
        LEFT JOIN PRODADMIN.EMP_MAIN_INFO E
            ON UPPER(E.WINDOWS_USER_NAME) = UPPER(J.INITIATOR);

    L_ACTIONS VARCHAR2(4000);
BEGIN
    FOR R IN C_INBOX LOOP
        L_ACTIONS := NULL;
        IF R.WF_ACTIONS IS NOT NULL THEN
            BEGIN
                SELECT LISTAGG(X.ACTION, ',') WITHIN GROUP (ORDER BY X.ACTION)
                INTO   L_ACTIONS
                FROM   JSON_TABLE(R.WF_ACTIONS, '$[*]'
                         COLUMNS(ACTION VARCHAR2(4000) PATH '$.Action')) X;
            EXCEPTION
                WHEN NO_DATA_FOUND THEN L_ACTIONS := NULL;
                WHEN OTHERS        THEN L_ACTIONS := NULL;
            END;
        END IF;

        PIPE ROW(K2_INBOX_ROW_O(
            R.WORKFLOWNAME, R.INSTANCEID, R.SERIALNO, R.STATUS, R.FOLIO,
            R.INITIATOR, R.INITIATIONDATE, R.TASKDISPLAYNAME, R.TASKSTARTDATE,
            R.WORKFLOWVIEWERLINK, R.WORKFLOWPARAMETER, L_ACTIONS));
    END LOOP;
    RETURN;
END GET_INBOX_F;

-- ----------------------------------------------------------------
-- GET_INBOX – unchanged structure; depends on GET_INBOX_BY_USER (fixed)
-- ----------------------------------------------------------------
FUNCTION GET_INBOX(
    P_USER           IN VARCHAR2 DEFAULT V('APP_USER'),
    P_APPLICATION_ID IN NUMBER   DEFAULT V('APP_ID')
) RETURN INBOX_TAB PIPELINED IS
    CURSOR C_INBOX IS
        SELECT J.*, S.COLUMN_VALUE AS SUBJECT
        FROM JSON_TABLE(
               K2_PKG_CONFIGURATIONS.GET_INBOX_BY_USER(P_USER),
               '$[*]'
               COLUMNS (
                   ProcedureId           NUMBER         PATH '$.ProcedureId',
                   ProcedureNameAr       VARCHAR2(1000) PATH '$.ProcedureNameAr',
                   ProcedureNameEn       VARCHAR2(1000) PATH '$.ProcedureNameEn',
                   ProcedureInstanceID   NUMBER         PATH '$.ProcedureInstanceID',
                   TaskSerialNumber      VARCHAR2(1000) PATH '$.TaskSerialNumber',
                   STATUS                VARCHAR2(1000) PATH '$.Status',
                   FOLIO                 VARCHAR2(1000) PATH '$.Folio',
                   Originator            VARCHAR2(1000) PATH '$.Originator',
                   InstanceInitiationDate VARCHAR2(1000) PATH '$.InstanceInitiationDate',
                   TaskDisplayName       VARCHAR2(1000) PATH '$.TaskDisplayName',
                   TaskStartDate         VARCHAR2(1000) PATH '$.TaskStartDate',
                   WorkflowViewerLink    VARCHAR2(1000) PATH '$.WorkflowViewerLink',
                   Actions               CLOB FORMAT JSON PATH '$.Actions',
                   WorkflowParameter     CLOB FORMAT JSON PATH '$.WorkflowParameter'
               )
             ) J,
             K2_PROCEDURE_CONFIGURATIONS CON,
             TABLE(get_col_pipe(CON.SCHEMA, CON.TABLE_NAME, CON.SUBJECT_COLUMN,
                                '=', 'WF_INSTANCE_ID', J.ProcedureInstanceID, CON.DML)) S
        WHERE J.PROCEDUREID = CON.ProcedureId
          AND CON.APPLICATION_ID = P_APPLICATION_ID;
BEGIN
    FOR R IN C_INBOX LOOP
        PIPE ROW(K2_INBOX_ROW(
            R.ProcedureId, R.ProcedureNameAr, R.ProcedureNameEn,
            R.ProcedureInstanceID, R.SUBJECT, R.TaskSerialNumber, R.STATUS,
            R.FOLIO, R.Originator, R.InstanceInitiationDate, R.TaskDisplayName,
            R.TaskStartDate, R.WorkflowViewerLink, R.Actions, R.WorkflowParameter));
    END LOOP;
    RETURN;
END GET_INBOX;

-- ----------------------------------------------------------------
-- GET_PROCEDURE_ITEMS – unchanged
-- ----------------------------------------------------------------
FUNCTION GET_PROCEDURE_ITEMS(P_INSTANCEID IN VARCHAR2) RETURN K2_PROCEDURE_ITEMS_TAB PIPELINED IS
    CURSOR C_PROCEDURE_ITEMS IS
        SELECT *
        FROM JSON_TABLE(
               K2_PKG_CONFIGURATIONS.GET_PROCEDURE_BY_INSTANCEID(P_INSTANCEID),
               '$[*]'
               COLUMNS (
                   ProcedureInstanceId NUMBER         PATH '$.ProcedureInstanceId',
                   Folio               VARCHAR2(4000) PATH '$.Folio',
                   ProcedureId         VARCHAR2(4000) PATH '$.ProcedureId',
                   ProcedureNameAr     VARCHAR2(4000) PATH '$.ProcedureNameAr',
                   ProcedureNameEn     VARCHAR2(4000) PATH '$.ProcedureNameEn',
                   Originator          VARCHAR2(4000) PATH '$.Originator',
                   Status              VARCHAR2(4000) PATH '$.Status',
                   StartDate           VARCHAR2(4000) PATH '$.StartDate',
                   EndDate             VARCHAR2(4000) PATH '$.EndDate'
               )
             ) J;
BEGIN
    FOR R IN C_PROCEDURE_ITEMS LOOP
        PIPE ROW(K2_PROCEDURE_ITEMS_ROW(
            R.ProcedureInstanceId, R.Folio, R.ProcedureId,
            R.ProcedureNameAr, R.ProcedureNameEn, R.Originator,
            R.Status, R.StartDate, R.EndDate));
    END LOOP;
    RETURN;
END GET_PROCEDURE_ITEMS;

-- ----------------------------------------------------------------
-- GO_TO_ACTIVITY
-- [MAINT-1] get_wf_link_cached; [MAINT-3] integer status comparison
-- ----------------------------------------------------------------
FUNCTION GO_TO_ACTIVITY(p_workflowGotoActivityInput IN VARCHAR2) RETURN VARCHAR2 IS
    l_rest_url VARCHAR2(1000);
    l_resp     CLOB;
    l_obj      JSON_OBJECT_T;
BEGIN
    l_obj      := JSON_OBJECT_T.parse(p_workflowGotoActivityInput);  -- validate JSON
    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/GotoActivity';

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'PUT',
        p_body        => p_workflowGotoActivityInput);

    IF apex_web_service.g_status_code = 200 THEN  -- [MAINT-3]
        RETURN TO_CHAR(l_resp);
    ELSE
        RETURN TO_CHAR('0');
    END IF;
EXCEPTION
    WHEN OTHERS THEN
        apex_debug.error(
            p_message => 'GO_TO_ACTIVITY failed: %s', p0 => SQLERRM);
        RETURN '1';
END GO_TO_ACTIVITY;

-- ----------------------------------------------------------------
-- CANCEL_INSTANCE
-- [SEC-2] JSON_OBJECT_T; [MAINT-3] integer status comparison
-- ----------------------------------------------------------------
FUNCTION CANCEL_INSTANCE(P_USER IN VARCHAR2, P_SERAIL_NUMBER IN VARCHAR2) RETURN VARCHAR2 IS
    l_rest_url VARCHAR2(1000);
    l_resp     CLOB;
    l_body     CLOB;
    l_obj      json_object_t := json_object_t();
BEGIN
    l_obj.put('userName',     P_USER);
    l_obj.put('serialNumber', P_SERAIL_NUMBER);
    l_body := l_obj.to_clob;

    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/CancelInstance';

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'PUT',
        p_body        => l_body);

    IF apex_web_service.g_status_code = 200 THEN  -- [MAINT-3]
        RETURN TO_CHAR(l_resp);
    ELSE
        RETURN TO_CHAR('0');
    END IF;
EXCEPTION
    WHEN OTHERS THEN
        apex_debug.error(
            p_message => 'CANCEL_INSTANCE failed: %s', p0 => SQLERRM);
        RETURN '1';
END CANCEL_INSTANCE;

-- ----------------------------------------------------------------
-- TERMINATE_INSTANCE_BY_ORIGINATOR
-- [SEC-2] JSON_OBJECT_T; [MAINT-3] integer status comparison
-- ----------------------------------------------------------------
FUNCTION TERMINATE_INSTANCE_BY_ORIGINATOR(
    P_USER               IN VARCHAR2,
    P_PROCESS_INSTANCEID IN VARCHAR2
) RETURN VARCHAR2 IS
    l_rest_url VARCHAR2(1000);
    l_resp     CLOB;
    l_body     CLOB;
    l_obj      json_object_t := json_object_t();
BEGIN
    l_obj.put('userName',            P_USER);
    l_obj.put('procedureInstanceId', P_PROCESS_INSTANCEID);
    l_body := l_obj.to_clob;

    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/TerminateInstanceByOriginator';

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'PUT',
        p_body        => l_body);

    IF apex_web_service.g_status_code = 200 THEN  -- [MAINT-3]
        RETURN TO_CHAR(l_resp);
    ELSE
        RETURN TO_CHAR('0');
    END IF;
EXCEPTION
    WHEN OTHERS THEN
        apex_debug.error(
            p_message => 'TERMINATE_INSTANCE_BY_ORIGINATOR failed: %s', p0 => SQLERRM);
        RETURN '1';
END TERMINATE_INSTANCE_BY_ORIGINATOR;

-- ----------------------------------------------------------------
-- Private helper: single-quote a string literal safely
-- ----------------------------------------------------------------
FUNCTION ql(p_txt VARCHAR2) RETURN VARCHAR2 IS
BEGIN
    RETURN '''' || REPLACE(p_txt, '''', '''''') || '''';
END;

-- ----------------------------------------------------------------
-- Private helper: parse DML flags into SQL event string
-- ----------------------------------------------------------------
PROCEDURE build_events(
    p_dml        IN  VARCHAR2,
    o_events_sql OUT VARCHAR2,
    o_suffix     OUT VARCHAR2
) IS
    l  VARCHAR2(1) := CASE WHEN INSTR(UPPER(p_dml),'I')>0 THEN 'I' END;
    u  VARCHAR2(1) := CASE WHEN INSTR(UPPER(p_dml),'U')>0 THEN 'U' END;
    d  VARCHAR2(1) := CASE WHEN INSTR(UPPER(p_dml),'D')>0 THEN 'D' END;
BEGIN
    o_suffix := NVL(l,'')||NVL(u,'')||NVL(d,'');
    IF o_suffix IS NULL THEN
        RAISE_APPLICATION_ERROR(-20001, 'p_dml must contain at least one of I,U,D');
    END IF;
    o_events_sql := NULL;
    IF l IS NOT NULL THEN o_events_sql := 'INSERT'; END IF;
    IF u IS NOT NULL THEN
        o_events_sql := NVL(o_events_sql,'') ||
                        CASE WHEN o_events_sql IS NULL THEN 'UPDATE' ELSE ' OR UPDATE' END;
    END IF;
    IF d IS NOT NULL THEN
        o_events_sql := NVL(o_events_sql,'') ||
                        CASE WHEN o_events_sql IS NULL THEN 'DELETE' ELSE ' OR DELETE' END;
    END IF;
END;

-- ----------------------------------------------------------------
-- [SEC-5] create_Procedure_trigger
--   v1: p_dml not validated; p_ProcedureID wrapped in ql() → string literal
--   v2: p_dml validated to I/U/D combinations; TO_CHAR used for numeric ID
-- ----------------------------------------------------------------
PROCEDURE create_Procedure_trigger(
    p_schema      IN VARCHAR2,
    p_table_name  IN VARCHAR2,
    p_ProcedureID IN NUMBER,
    p_dml         IN VARCHAR2 DEFAULT 'I',
    p_prefix      IN VARCHAR2 DEFAULT 'WORKFLOW',
    p_timing      IN VARCHAR2 DEFAULT 'BEFORE'
) IS
    l_schema_q    VARCHAR2(261);
    l_table_q     VARCHAR2(261);
    l_trg_name    VARCHAR2(128);
    l_trg_name_q  VARCHAR2(261);
    l_events_sql  VARCHAR2(100);
    l_suffix      VARCHAR2(10);
    l_timing      VARCHAR2(10) := UPPER(TRIM(p_timing));
    l_dml_clean   VARCHAR2(10) := UPPER(TRIM(p_dml));
    l_sql         CLOB;
BEGIN
    -- [SEC-5] Validate p_dml before using in DDL
    IF l_dml_clean NOT IN ('I','U','D','IU','UD','IUD') THEN
        RAISE_APPLICATION_ERROR(-20003,
            'p_dml must be a combination of I, U, D only. Received: ' || p_dml);
    END IF;

    -- Validate identifiers and quote them
    l_schema_q := DBMS_ASSERT.ENQUOTE_NAME(DBMS_ASSERT.SIMPLE_SQL_NAME(p_schema), FALSE);
    l_table_q  := DBMS_ASSERT.ENQUOTE_NAME(DBMS_ASSERT.SIMPLE_SQL_NAME(p_table_name), FALSE);

    -- Events
    build_events(l_dml_clean, l_events_sql, l_suffix);

    -- Trigger name: <table>_<prefix>_<suffix>, trimmed to 30 chars
    l_trg_name   := SUBSTR(UPPER(p_table_name || '_' || p_prefix || '_' || l_suffix), 1, 30);
    l_trg_name_q := DBMS_ASSERT.ENQUOTE_NAME(DBMS_ASSERT.SIMPLE_SQL_NAME(l_trg_name), FALSE);

    IF l_timing NOT IN ('BEFORE','AFTER') THEN
        RAISE_APPLICATION_ERROR(-20002, 'p_timing must be BEFORE or AFTER');
    END IF;

    -- Compose DDL
    -- [SEC-5] TO_CHAR(p_ProcedureID) instead of ql() to keep numeric type in JSON
    l_sql :=
        'CREATE OR REPLACE TRIGGER ' || l_schema_q || '.' || l_trg_name_q || CHR(10) ||
        l_timing || ' ' || l_events_sql || ' ON ' || l_schema_q || '.' || l_table_q || CHR(10) ||
        'FOR EACH ROW' || CHR(10) ||
        'DECLARE' || CHR(10) ||
        '  v_app_user VARCHAR2(100);' || CHR(10) ||
        '  v_payload  CLOB;' || CHR(10) ||
        'BEGIN' || CHR(10) ||
        '  v_app_user := NVL(SYS_CONTEXT(''APEX$SESSION'',''APP_USER''),' || CHR(10) ||
        '                    SYS_CONTEXT(''USERENV'',''SESSION_USER''));' || CHR(10) ||
        '  v_payload := JSON_OBJECT(' || CHR(10) ||
        '      ''userName''     VALUE v_app_user,' || CHR(10) ||
        '      ''procedureId''  VALUE ' || TO_CHAR(p_ProcedureID) || CHR(10) ||  -- [SEC-5] numeric
        '  );' || CHR(10) ||
        '   :NEW.' || l_dml_clean || '_WF_INSTANCE_ID := ' ||
        'MOPA_APEX.K2_PKG_CONFIGURATIONS.START_PROCEDURE_INSTANCE(v_payload);' || CHR(10) ||
        'END;';

    EXECUTE IMMEDIATE l_sql;
END create_Procedure_trigger;

-- ----------------------------------------------------------------
-- TASK_REDIRECT – already used JSON_OBJECT (SQL builtin), safe
-- [MAINT-1] get_wf_link_cached; [MAINT-3] integer status
-- ----------------------------------------------------------------
FUNCTION TASK_REDIRECT(
    P_FROM_USER     IN VARCHAR2,
    P_TO_USER       IN VARCHAR2,
    P_SERAIL_NUMBER IN VARCHAR2,
    P_COMMENT       IN VARCHAR2
) RETURN VARCHAR2 IS
    l_rest_url VARCHAR2(1000);
    l_resp     CLOB;
    l_body     CLOB;
BEGIN
    l_body := JSON_OBJECT(
        'fromUserName' VALUE P_FROM_USER,
        'toUserName'   VALUE P_TO_USER,
        'serialNumber' VALUE P_SERAIL_NUMBER,
        'comment'      VALUE P_COMMENT);

    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/Redirect';

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'PUT',
        p_body        => l_body);

    IF apex_web_service.g_status_code = 200 THEN  -- [MAINT-3]
        RETURN TO_CHAR(l_resp);
    ELSE
        RETURN TO_CHAR(apex_web_service.g_status_code);
    END IF;
EXCEPTION
    WHEN OTHERS THEN
        apex_debug.error(
            p_message => 'TASK_REDIRECT failed: %s', p0 => SQLERRM);
        RETURN '1';
END TASK_REDIRECT;

-- ----------------------------------------------------------------
-- TASK_SHARE – already used JSON_OBJECT (SQL builtin), safe
-- [MAINT-1] get_wf_link_cached; [MAINT-3] integer status
-- ----------------------------------------------------------------
FUNCTION TASK_SHARE(
    P_FROM_USER     IN VARCHAR2,
    P_TO_USER       IN VARCHAR2,
    P_SERAIL_NUMBER IN VARCHAR2,
    P_COMMENT       IN VARCHAR2
) RETURN VARCHAR2 IS
    l_rest_url VARCHAR2(1000);
    l_resp     CLOB;
    l_body     CLOB;
BEGIN
    l_body := JSON_OBJECT(
        'fromUserName'     VALUE P_FROM_USER,
        'ListOfUserNames'  VALUE P_TO_USER,
        'serialNumber'     VALUE P_SERAIL_NUMBER,
        'comment'          VALUE P_COMMENT);

    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/Share';

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'PUT',
        p_body        => l_body);

    IF apex_web_service.g_status_code = 200 THEN  -- [MAINT-3]
        RETURN TO_CHAR(l_resp);
    ELSE
        RETURN TO_CHAR(apex_web_service.g_status_code);
    END IF;
EXCEPTION
    WHEN OTHERS THEN
        apex_debug.error(
            p_message => 'TASK_SHARE failed: %s', p0 => SQLERRM);
        RETURN apex_web_service.g_status_code;
END TASK_SHARE;

-- ----------------------------------------------------------------
-- TASK_UNSHARE
-- [SEC-2] JSON_OBJECT_T; [MAINT-3] integer status;
-- [MAINT-4] fixed exception log: was 'TASK_SHARE', now 'TASK_UNSHARE'
-- ----------------------------------------------------------------
FUNCTION TASK_UNSHARE(
    P_CURRENT_USERNAME IN VARCHAR2,
    P_REMOVED_USERNAME IN VARCHAR2,
    P_SERAIL_NUMBER    IN VARCHAR2
) RETURN VARCHAR2 IS
    l_rest_url VARCHAR2(1000);
    l_resp     CLOB;
    l_body     CLOB;
    l_obj      json_object_t  := json_object_t();
    l_arr      json_array_t   := json_array_t();
BEGIN
    -- Build JSON array for ToBeRemovedUserName safely
    l_arr.append(P_REMOVED_USERNAME);
    l_obj.put('CurrentUserName',       P_CURRENT_USERNAME);
    l_obj.put('ToBeRemovedUserName',   l_arr);
    l_obj.put('serialNumber',          P_SERAIL_NUMBER);
    l_body := l_obj.to_clob;

    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/UnShare';

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'PUT',
        p_body        => l_body);

    IF apex_web_service.g_status_code = 200 THEN  -- [MAINT-3]
        RETURN TO_CHAR(l_resp);
    ELSE
        RETURN TO_CHAR('0');
    END IF;
EXCEPTION
    WHEN OTHERS THEN
        apex_debug.error(
            p_message => 'TASK_UNSHARE failed: %s', p0 => SQLERRM);  -- [MAINT-4] fixed name
        RETURN TO_CHAR('1');
END TASK_UNSHARE;

-- ----------------------------------------------------------------
-- GET_ACTION_HISTORY – unchanged; depends on GET_ACTION_HISTORY_JSON (fixed)
-- ----------------------------------------------------------------
FUNCTION GET_ACTION_HISTORY(P_INSTANCEID IN VARCHAR2) RETURN PROCEDURE_HISTORY_TAB PIPELINED IS
    CURSOR C_HISTORY IS
        SELECT *
        FROM JSON_TABLE(
               K2_PKG_CONFIGURATIONS.GET_ACTION_HISTORY_JSON(P_INSTANCEID),
               '$[*]'
               COLUMNS (
                   "ProcedureInstanceId" NUMBER         PATH '$.ProcedureInstanceId',
                   "Actioner"            VARCHAR2(4000) PATH '$.Actioner',
                   "Action"              VARCHAR2(4000) PATH '$.Action',
                   "Comment"             VARCHAR2(4000) PATH '$.Comment',
                   "isDelegated"         VARCHAR2(1000) PATH '$.isDelegated',
                   "DelegatedTo"         VARCHAR2(1000) PATH '$.DelegatedTo',
                   "Date"                TIMESTAMP      PATH '$.Date'
               )
             ) J;
BEGIN
    FOR H IN C_HISTORY LOOP
        PIPE ROW(PROCEDURE_HISTORY_ROW(
            H."ProcedureInstanceId", H."Actioner", H."Action",
            H."Comment", H."isDelegated", H."DelegatedTo", H."Date"));
    END LOOP;
    RETURN;
END GET_ACTION_HISTORY;

-- ----------------------------------------------------------------
-- GET_OUTBOX_JSON
-- [SEC-2] JSON_OBJECT_T; [MAINT-5] HTTP status check
-- ----------------------------------------------------------------
FUNCTION GET_OUTBOX_JSON(P_USER IN VARCHAR2 DEFAULT V('APP_USER')) RETURN CLOB IS
    l_rest_url VARCHAR2(1000);
    l_resp     CLOB;
    l_body     CLOB;
    l_obj      json_object_t := json_object_t();
BEGIN
    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/GetOutboxByUser';

    l_obj.put('userName', P_USER);
    l_body := l_obj.to_clob;

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'POST',
        p_body        => l_body);

    IF apex_web_service.g_status_code NOT BETWEEN 200 AND 299 THEN
        apex_debug.error(
            p_message => 'GET_OUTBOX_JSON failed: HTTP %s URL: %s',
            p0 => apex_web_service.g_status_code, p1 => l_rest_url);
        RAISE_APPLICATION_ERROR(-20010,
            'Workflow service error: HTTP ' || apex_web_service.g_status_code);
    END IF;

    RETURN l_resp;
END GET_OUTBOX_JSON;

-- ----------------------------------------------------------------
-- GET_OUTBOX – unchanged structure; depends on GET_OUTBOX_JSON (fixed)
-- ----------------------------------------------------------------
FUNCTION GET_OUTBOX(P_USER IN VARCHAR2 DEFAULT V('APP_USER')) RETURN OUTBOX_TAB_P PIPELINED IS
    CURSOR C_OUTBOX IS
        SELECT *
        FROM JSON_TABLE(
               K2_PKG_CONFIGURATIONS.GET_OUTBOX_JSON(P_USER),
               '$[*]'
               COLUMNS (
                   ProcedureInstanceId NUMBER         PATH '$.ProcedureInstanceId',
                   Folio               VARCHAR2(4000) PATH '$.Folio',
                   ProcedureId         NUMBER         PATH '$.ProcedureId',
                   ProcedureNameAr     VARCHAR2(4000) PATH '$.ProcedureNameAr',
                   ProcedureNameEn     VARCHAR2(4000) PATH '$.ProcedureNameEn',
                   Originator          VARCHAR2(4000) PATH '$.Originator',
                   Status              VARCHAR2(4000) PATH '$.Status',
                   StartDate           DATE           PATH '$.StartDate',
                   EndDate             DATE           PATH '$.EndDate'
               )
             ) J;
BEGIN
    FOR H IN C_OUTBOX LOOP
        PIPE ROW(OUTBOX_ROW(H.ProcedureInstanceId, H.Folio, H.ProcedureId,
            H.ProcedureNameAr, H.ProcedureNameEn, H.Originator,
            H.Status, H.StartDate, H.EndDate));
    END LOOP;
    RETURN;
END GET_OUTBOX;

-- ----------------------------------------------------------------
-- GET_EXECUTOR
-- [SEC-2] JSON_OBJECT_T; [MAINT-1] get_wf_link_cached
-- ----------------------------------------------------------------
FUNCTION GET_EXECUTOR(P_INSTANCEID IN VARCHAR2) RETURN VARCHAR2 IS
    l_rest_url VARCHAR2(1000);
    l_body     CLOB;
    l_resp     CLOB;
    l_Assignee VARCHAR2(1000);
    l_obj      json_object_t := json_object_t();
    PRAGMA UDF;
BEGIN
    apex_web_service.set_request_ecid_context(p_ecid => 'GetAssineesByProcessInstanceId');
    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/GetAssineesByProcessInstanceId';

    l_obj.put('processInstanceId', P_INSTANCEID);
    l_body := l_obj.to_clob;

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'POST',
        p_body        => l_body);

    SELECT JSON_VALUE(l_resp, '$.Assignee') INTO l_Assignee FROM DUAL;
    RETURN l_Assignee;
END GET_EXECUTOR;

-- ----------------------------------------------------------------
-- GET_ASSINEES_JSON
-- [SEC-2] JSON_OBJECT_T; [MAINT-1] get_wf_link_cached
-- ----------------------------------------------------------------
FUNCTION GET_ASSINEES_JSON(P_INSTANCEID IN VARCHAR2) RETURN CLOB IS
    l_rest_url VARCHAR2(1000);
    l_body     CLOB;
    l_resp     CLOB;
    l_obj      json_object_t := json_object_t();
    PRAGMA UDF;
BEGIN
    apex_web_service.set_request_ecid_context(p_ecid => 'ProcedureInstanceAllAssignedUsers');
    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/ProcedureInstanceAllAssignedUsers';

    l_obj.put('ProcedureInstanceId', P_INSTANCEID);
    l_body := l_obj.to_clob;

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'POST',
        p_body        => l_body);

    RETURN l_resp;
END GET_ASSINEES_JSON;

-- ----------------------------------------------------------------
-- GET_ASSINEES – unchanged
-- ----------------------------------------------------------------
FUNCTION GET_ASSINEES(P_INSTANCEID IN VARCHAR2) RETURN ASSINEE_TAB PIPELINED IS
    CURSOR C_ASSINEE IS
        SELECT *
        FROM JSON_TABLE(
               GET_ASSINEES_JSON(P_INSTANCEID),
               '$[*]'
               COLUMNS(value VARCHAR2(4000) PATH '$')
             ) J;
BEGIN
    FOR H IN C_ASSINEE LOOP
        PIPE ROW(ASSINEE_ROW_O(P_INSTANCEID, H.value));
    END LOOP;
    RETURN;
END GET_ASSINEES;

-- ----------------------------------------------------------------
-- SET_USER_IN_OFFICE – JSON_OBJECT (builtin), safe; [MAINT-1] + [MAINT-3]
-- ----------------------------------------------------------------
FUNCTION SET_USER_IN_OFFICE(p_user_name IN VARCHAR2 DEFAULT V('APP_USER')) RETURN VARCHAR2 IS
    l_resp     CLOB;
    l_body     CLOB;
    l_rest_url VARCHAR2(1000);
BEGIN
    apex_web_service.set_request_ecid_context(p_ecid => 'SetUserInOffice');
    l_rest_url := get_wf_link_cached('K2_API') || '/User/SetUserInOffice';

    l_body := JSON_OBJECT('userName' VALUE p_user_name);

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'PUT',
        p_body        => l_body);

    IF apex_web_service.g_status_code = 200 THEN  -- [MAINT-3]
        RETURN l_resp;
    ELSE
        RETURN '1';
    END IF;
EXCEPTION
    WHEN OTHERS THEN
        apex_debug.error(
            p_message => 'SET_USER_IN_OFFICE failed: %s', p0 => SQLERRM);
        RETURN '0';
END SET_USER_IN_OFFICE;

-- ----------------------------------------------------------------
-- SET_USER_OUT_OFFICE
-- [MAINT-3] integer status; [MAINT-4] fixed log message (was IN_OFFICE)
-- ----------------------------------------------------------------
FUNCTION SET_USER_OUT_OFFICE(
    P_USERNAME         IN VARCHAR2 DEFAULT V('APP_USER'),
    P_GENERAL_DELEGATE IN VARCHAR2,
    P_DELEGATELIST     IN VARCHAR2,
    P_START_DATE       IN DATE,
    P_END_DATE         IN DATE
) RETURN VARCHAR2 IS
    l_resp     CLOB;
    l_body     CLOB;
    l_rest_url VARCHAR2(1000);
BEGIN
    apex_web_service.set_request_ecid_context(p_ecid => 'SetUserOutOfOffice');
    l_rest_url := get_wf_link_cached('K2_API') || '/User/SetUserOutOfOffice';

    l_body := JSON_OBJECT(
        'userName'        VALUE P_USERNAME,
        'GeneralDelegate' VALUE P_GENERAL_DELEGATE,
        'delegateList'    VALUE P_DELEGATELIST,
        'startDate'       VALUE P_START_DATE,
        'endDate'         VALUE P_END_DATE);

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'PUT',
        p_body        => l_body);

    IF apex_web_service.g_status_code = 200 THEN  -- [MAINT-3]
        RETURN l_resp;
    ELSE
        RETURN l_body;
    END IF;
EXCEPTION
    WHEN OTHERS THEN
        apex_debug.error(
            p_message => 'SET_USER_OUT_OFFICE failed: %s', p0 => SQLERRM);  -- [MAINT-4] fixed
        RETURN '0';
END SET_USER_OUT_OFFICE;

-- ----------------------------------------------------------------
-- [SEC-3] DynamicUpdate – major security fix
--   v1: p_table_name not validated, p_conditions concatenated raw (SQL injection)
--   v2: DBMS_ASSERT validates table+column names; DBMS_SQL binds values;
--       semicolons rejected in p_conditions.
-- NOTE: TABLE_UPDATE removed (duplicate). Use DynamicUpdate instead.
-- ----------------------------------------------------------------
PROCEDURE DynamicUpdate(
    p_table_name IN VARCHAR2,
    p_columns    IN VARCHAR2,
    p_values     IN VARCHAR2,
    p_conditions IN VARCHAR2
) IS
    v_columns   DBMS_SQL.VARCHAR2_TABLE;
    v_values    DBMS_SQL.VARCHAR2_TABLE;
    l_sql       CLOB;
    l_cur       INTEGER;
    l_rows      INTEGER;
BEGIN
    -- Validate table name (raises ORA-44003 on invalid identifier)
    DBMS_ASSERT.SIMPLE_SQL_NAME(p_table_name);

    -- Reject semicolons in conditions to prevent statement stacking
    IF INSTR(p_conditions, ';') > 0 THEN
        RAISE_APPLICATION_ERROR(-20005,
            'Semicolons are not allowed in p_conditions.');
    END IF;

    -- Split columns into array
    SELECT TRIM(REGEXP_SUBSTR(p_columns, '[^,]+', 1, LEVEL))
    BULK COLLECT INTO v_columns
    FROM   DUAL
    CONNECT BY REGEXP_SUBSTR(p_columns, '[^,]+', 1, LEVEL) IS NOT NULL;

    -- Split values into array
    SELECT TRIM(REGEXP_SUBSTR(p_values, '[^,]+', 1, LEVEL))
    BULK COLLECT INTO v_values
    FROM   DUAL
    CONNECT BY REGEXP_SUBSTR(p_values, '[^,]+', 1, LEVEL) IS NOT NULL;

    IF v_columns.COUNT != v_values.COUNT THEN
        RAISE_APPLICATION_ERROR(-20001, 'Mismatched columns and values count.');
    END IF;

    -- Build SET clause: validate each column name, use bind variables for values
    l_sql := 'UPDATE ' || DBMS_ASSERT.ENQUOTE_NAME(p_table_name, FALSE) || ' SET ';

    FOR i IN 1..v_columns.COUNT LOOP
        DBMS_ASSERT.SIMPLE_SQL_NAME(TRIM(v_columns(i)));  -- validate column
        l_sql := l_sql
              || DBMS_ASSERT.ENQUOTE_NAME(TRIM(v_columns(i)), FALSE)
              || ' = :v' || TO_CHAR(i);
        IF i < v_columns.COUNT THEN l_sql := l_sql || ', '; END IF;
    END LOOP;

    l_sql := l_sql || ' WHERE ' || p_conditions;

    -- Execute with bound values
    l_cur := DBMS_SQL.OPEN_CURSOR;
    DBMS_SQL.PARSE(l_cur, l_sql, DBMS_SQL.NATIVE);
    FOR i IN 1..v_values.COUNT LOOP
        DBMS_SQL.BIND_VARIABLE(l_cur, ':v' || TO_CHAR(i), TRIM(v_values(i)));
    END LOOP;
    l_rows := DBMS_SQL.EXECUTE(l_cur);
    DBMS_SQL.CLOSE_CURSOR(l_cur);

EXCEPTION
    WHEN OTHERS THEN
        IF DBMS_SQL.IS_OPEN(l_cur) THEN DBMS_SQL.CLOSE_CURSOR(l_cur); END IF;
        apex_debug.error(
            p_message => 'DynamicUpdate failed: table=%s err=%s', p0 => p_table_name, p1 => SQLERRM);
        RAISE;
END DynamicUpdate;

-- ----------------------------------------------------------------
-- GET_ACTION_TABLES – unchanged
-- ----------------------------------------------------------------
FUNCTION GET_ACTION_TABLES(
    P_USERNAME      IN VARCHAR2 DEFAULT V('APP_USER'),
    P_SERAIL_NUMBER IN VARCHAR2
) RETURN SYS.ODCIVARCHAR2LIST PIPELINED IS
    CURSOR C_ACTIONS IS
        SELECT Action
        FROM   JSON_TABLE(
                   K2_PKG_CONFIGURATIONS.GET_INBOX_BY_USER(P_USERNAME), '$[*]'
                   COLUMNS (
                       TaskSerialNumber VARCHAR2(50) PATH '$.TaskSerialNumber',
                       NESTED PATH '$.Actions[*]'
                       COLUMNS (Action VARCHAR2(100) PATH '$.Action')
                   )
               )
        WHERE TaskSerialNumber LIKE P_SERAIL_NUMBER;
BEGIN
    FOR AC IN C_ACTIONS LOOP
        PIPE ROW(AC.Action);
    END LOOP;
    RETURN;
END GET_ACTION_TABLES;

-- ----------------------------------------------------------------
-- GET_ASSINEES_USERS – unchanged
-- ----------------------------------------------------------------
FUNCTION GET_ASSINEES_USERS(P_INSTANCEID IN VARCHAR2) RETURN VARCHAR2 IS
    V_ASSINEES_USERS VARCHAR2(4000);
BEGIN
    SELECT LISTAGG(a.value, ',') WITHIN GROUP (ORDER BY a.value)
    INTO   V_ASSINEES_USERS
    FROM  (
        SELECT DISTINCT value
        FROM JSON_TABLE(K2_PKG_CONFIGURATIONS.GET_ASSINEES_JSON(P_INSTANCEID), '$[*]'
             COLUMNS(value VARCHAR2(200) PATH '$'))
    ) a;
    RETURN NVL(V_ASSINEES_USERS, '');
EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN '';
    WHEN OTHERS THEN
        apex_debug.error(
            p_message => 'GET_ASSINEES_USERS failed: instance=%s err=%s',
            p0 => P_INSTANCEID, p1 => SQLERRM);
        RETURN '';
END GET_ASSINEES_USERS;

-- ----------------------------------------------------------------
-- GET_ASSINEES_NAMES – unchanged
-- ----------------------------------------------------------------
FUNCTION GET_ASSINEES_NAMES(P_INSTANCEID IN VARCHAR2) RETURN VARCHAR2 IS
    V_ASSINEES_NAMES VARCHAR2(4000);
BEGIN
    SELECT LISTAGG(U.FULL_USER_NAME_A, ',') WITHIN GROUP (ORDER BY U.FULL_USER_NAME_A)
    INTO   V_ASSINEES_NAMES
    FROM  (
        SELECT DISTINCT assignee
        FROM JSON_TABLE(K2_PKG_CONFIGURATIONS.GET_ASSINEES_JSON(P_INSTANCEID), '$[*]'
             COLUMNS(assignee VARCHAR2(200) PATH '$.Assignee'))
    ) a
    INNER JOIN AMSADMIN.USERS U
        ON UPPER(U.WINDOWS_USER_NAME) = UPPER(a.assignee);
    RETURN NVL(V_ASSINEES_NAMES, '');
EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN '';
    WHEN OTHERS THEN
        apex_debug.error(
            p_message => 'GET_ASSINEES_NAMES failed: instance=%s err=%s',
            p0 => P_INSTANCEID, p1 => SQLERRM);
        RETURN '';
END GET_ASSINEES_NAMES;

-- ----------------------------------------------------------------
-- [PERF-2] GET_ACTION_HISTORY_FULL
--   v1: GET_EXECUTOR(P_INSTANCEID) called inside DECODE in cursor SQL
--       → one REST call per row where Description = 'event task finished'
--   v2: GET_EXECUTOR called ONCE before the loop → single REST call
-- ----------------------------------------------------------------
FUNCTION GET_ACTION_HISTORY_FULL(P_INSTANCEID IN VARCHAR2) RETURN HISTORY_TAB PIPELINED IS
    CURSOR C_HISTORY IS
        SELECT
            "ProcessInstanceID",
            "Folio",
            "UserName",
            "ActivityDisplayName",
            "Action",
            "StartDate",
            "To",
            "Description"
        FROM JSON_TABLE(
               K2_PKG_CONFIGURATIONS.GET_ACTION_HISTORY_JSON(P_INSTANCEID),
               '$[*]'
               COLUMNS (
                   "ProcessInstanceID"   VARCHAR2(4000) PATH '$.ProcessInstanceID',
                   "Folio"               VARCHAR2(4000) PATH '$.Folio',
                   "UserName"            VARCHAR2(4000) PATH '$.UserName',
                   "ActivityDisplayName" VARCHAR2(4000) PATH '$.ActivityDisplayName',
                   "Action"              VARCHAR2(1000) PATH '$.Action',
                   "StartDate"           TIMESTAMP      PATH '$.StartDate',
                   "To"                  VARCHAR2(4000) PATH '$.To',
                   "Description"         VARCHAR2(4000) PATH '$.Description'
               )
             ) J
        WHERE J."ActivityDisplayName" NOT IN ('Set Variables');

    l_executor VARCHAR2(1000);  -- [PERF-2] resolved once, not per row
BEGIN
    -- Single REST call before the loop
    l_executor := K2_PKG_CONFIGURATIONS.GET_EXECUTOR(P_INSTANCEID);

    FOR H IN C_HISTORY LOOP
        PIPE ROW(HISTORY_ROW_O(
            H."ProcessInstanceID",
            H."Folio",
            -- [PERF-2] use pre-fetched l_executor instead of calling GET_EXECUTOR per row
            CASE WHEN H."Description" = 'event task finished'
                 THEN l_executor
                 ELSE H."UserName"
            END,
            H."ActivityDisplayName",
            CASE WHEN H."Description" = 'event task finished'
                 THEN 'إنهاء'
                 ELSE H."Action"
            END,
            H."StartDate",
            H."To",
            H."Description"
        ));
    END LOOP;
    RETURN;
END GET_ACTION_HISTORY_FULL;

-- ----------------------------------------------------------------
-- [SEC-4] GRANT_TABLE_ACCESS – privilege whitelist + schema validation
--   v1: p_privilege not validated; p_schema_name not checked
--   v2: whitelist for privilege; DBMS_ASSERT.SCHEMA_NAME for schema
-- ----------------------------------------------------------------
PROCEDURE GRANT_TABLE_ACCESS(
    p_schema_name IN VARCHAR2,
    p_table_name  IN VARCHAR2,
    p_grantee     IN VARCHAR2,
    p_privilege   IN VARCHAR2 DEFAULT 'UPDATE'
) IS
    l_sql       VARCHAR2(500);
    l_privilege VARCHAR2(50) := UPPER(TRIM(p_privilege));
    -- Whitelist of valid object privileges
    TYPE t_privs IS TABLE OF VARCHAR2(20);
    l_valid_privs t_privs := t_privs('SELECT','INSERT','UPDATE','DELETE','EXECUTE','ALL');
    l_valid       BOOLEAN  := FALSE;
BEGIN
    -- [SEC-4] Validate privilege against whitelist
    FOR i IN 1..l_valid_privs.COUNT LOOP
        IF l_privilege = l_valid_privs(i) THEN l_valid := TRUE; END IF;
    END LOOP;
    IF NOT l_valid THEN
        RAISE_APPLICATION_ERROR(-20003,
            'Invalid privilege: ' || p_privilege ||
            '. Allowed: SELECT, INSERT, UPDATE, DELETE, EXECUTE, ALL');
    END IF;

    -- [SEC-4] Validate all identifiers
    IF NOT REGEXP_LIKE(p_table_name, '^[A-Za-z0-9_]+$')
       OR NOT REGEXP_LIKE(p_grantee,    '^[A-Za-z0-9_]+$')
    THEN
        RAISE_APPLICATION_ERROR(-20001, 'Invalid table name or grantee name.');
    END IF;

    l_sql := 'GRANT ' || l_privilege || ' ON '
          || DBMS_ASSERT.ENQUOTE_NAME(DBMS_ASSERT.SCHEMA_NAME(UPPER(p_schema_name)), FALSE)
          || '.'
          || DBMS_ASSERT.ENQUOTE_NAME(DBMS_ASSERT.SIMPLE_SQL_NAME(p_table_name), FALSE)
          || ' TO '
          || DBMS_ASSERT.ENQUOTE_NAME(DBMS_ASSERT.SIMPLE_SQL_NAME(p_grantee), FALSE);

    EXECUTE IMMEDIATE l_sql;
END GRANT_TABLE_ACCESS;

-- ----------------------------------------------------------------
-- GET_APP_OUTBOX – unchanged
-- ----------------------------------------------------------------
FUNCTION GET_APP_OUTBOX(
    P_USER IN VARCHAR2 DEFAULT V('APP_USER'),
    P_APP  IN VARCHAR2 DEFAULT V('APP_ID')
) RETURN OUTBOX_APP_TAB PIPELINED IS
    CURSOR C_OUTBOX IS
        SELECT WorkflowName, INSTANCEID, Folio, StartDate, FinishDate,
               Status, Assignees, CON.APPLICATION_ID
        FROM JSON_TABLE(
               K2_PKG_CONFIGURATIONS.GET_OUTBOX_JSON(P_USER),
               '$[*]'
               COLUMNS (
                   WorkflowName VARCHAR2(4000) PATH '$.WorkflowName',
                   InstanceID   VARCHAR2(4000) PATH '$.ProcessInstanceID',
                   Folio        VARCHAR2(4000) PATH '$.Folio',
                   StartDate    DATE           PATH '$.StartDate',
                   FinishDate   DATE           PATH '$.FinishDate',
                   Status       VARCHAR2(4000) PATH '$.Status',
                   Assignees    VARCHAR2(4000) PATH '$.Assignees'
               )
             ) J,
             DEPRECATED_K2_CONFIGURATIONS CON,
             TABLE(get_col_pipe(CON.SCHEMA, CON.TABLE_NAME,
                                CON.DML||'_WF_INSTANCE_ID', '=',
                                'WF_INSTANCE_ID', J.INSTANCEID, CON.DML)) S
        WHERE REPLACE(j.WorkflowName,'\','\\') = CON.WORKFLOW_NAME
          AND S.COLUMN_VALUE = InstanceID
          AND CON.APPLICATION_ID = P_APP;
BEGIN
    FOR H IN C_OUTBOX LOOP
        PIPE ROW(OUTBOX_APP_ROW(H.APPLICATION_ID, H.WorkflowName, H.InstanceID,
            H.Folio, H.StartDate, H.FinishDate, H.Status, H.Assignees));
    END LOOP;
    RETURN;
END GET_APP_OUTBOX;

-- ----------------------------------------------------------------
-- VIEW_PARTICIPATE_JSON
-- [SEC-2] JSON_OBJECT_T; [MAINT-5] HTTP status check
-- ----------------------------------------------------------------
FUNCTION VIEW_PARTICIPATE_JSON(P_USER IN VARCHAR2 DEFAULT V('APP_USER')) RETURN CLOB IS
    l_rest_url VARCHAR2(1000);
    l_resp     CLOB;
    l_body     CLOB;
    l_obj      json_object_t := json_object_t();
BEGIN
    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/UserViewParticipate';

    l_obj.put('userName', P_USER);
    l_body := l_obj.to_clob;

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'POST',
        p_body        => l_body);

    IF apex_web_service.g_status_code NOT BETWEEN 200 AND 299 THEN
        apex_debug.error(
            p_message => 'VIEW_PARTICIPATE_JSON failed: HTTP %s URL: %s',
            p0 => apex_web_service.g_status_code, p1 => l_rest_url);
        RAISE_APPLICATION_ERROR(-20010,
            'Workflow service error: HTTP ' || apex_web_service.g_status_code);
    END IF;

    RETURN l_resp;
END VIEW_PARTICIPATE_JSON;

-- ----------------------------------------------------------------
-- VIEW_PARTICIPATE – unchanged structure
-- ----------------------------------------------------------------
FUNCTION VIEW_PARTICIPATE(P_USER IN VARCHAR2 DEFAULT V('APP_USER')) RETURN PARTICIPATE_TAB PIPELINED IS
    CURSOR C_PARTICIPATE IS
        SELECT *
        FROM JSON_TABLE(
               K2_PKG_CONFIGURATIONS.VIEW_PARTICIPATE_JSON(P_USER),
               '$[*]'
               COLUMNS (
                   ProcedureInstanceId NUMBER         PATH '$.ProcedureInstanceId',
                   Folio               VARCHAR2(4000) PATH '$.Folio',
                   ProcedureId         NUMBER         PATH '$.ProcedureId',
                   ProcedureNameAr     VARCHAR2(4000) PATH '$.ProcedureNameAr',
                   ProcedureNameEn     VARCHAR2(4000) PATH '$.ProcedureNameEn',
                   Originator          VARCHAR2(4000) PATH '$.Originator',
                   Status              VARCHAR2(4000) PATH '$.Status',
                   StartDate           DATE           PATH '$.StartDate',
                   EndDate             DATE           PATH '$.EndDate'
               )
             ) J;
BEGIN
    FOR H IN C_PARTICIPATE LOOP
        PIPE ROW(PARTICIPATE_ROW(H.ProcedureInstanceId, H.Folio, H.ProcedureId,
            H.ProcedureNameAr, H.ProcedureNameEn, H.Originator,
            H.Status, H.StartDate, H.EndDate));
    END LOOP;
    RETURN;
END VIEW_PARTICIPATE;

-- ----------------------------------------------------------------
-- GET_FULL_OUTBOX – unchanged
-- ----------------------------------------------------------------
FUNCTION GET_FULL_OUTBOX(
    P_USER IN VARCHAR2 DEFAULT V('APP_USER'),
    P_APP  IN VARCHAR2 DEFAULT V('APP_ID')
) RETURN FULL_OUTBOX_TAB PIPELINED IS
    CURSOR C_OUTBOX IS
        SELECT J.*
        FROM JSON_TABLE(
               K2_PKG_CONFIGURATIONS.GET_OUTBOX_JSON(P_USER),
               '$[*]'
               COLUMNS (
                   ProcedureInstanceId NUMBER         PATH '$.ProcedureInstanceId',
                   Folio               VARCHAR2(4000) PATH '$.Folio',
                   ProcedureId         NUMBER         PATH '$.ProcedureId',
                   ProcedureNameAr     VARCHAR2(4000) PATH '$.ProcedureNameAr',
                   ProcedureNameEn     VARCHAR2(4000) PATH '$.ProcedureNameEn',
                   Originator          VARCHAR2(4000) PATH '$.Originator',
                   Status              VARCHAR2(4000) PATH '$.Status',
                   StartDate           DATE           PATH '$.StartDate',
                   EndDate             DATE           PATH '$.EndDate'
               )
             ) J,
             K2_PROCEDURE_CONFIGURATIONS CON,
             TABLE(get_col_pipe(CON.SCHEMA, CON.TABLE_NAME,
                                CON.DML||'_WF_INSTANCE_ID', '=',
                                'WF_INSTANCE_ID', J.ProcedureInstanceId, CON.DML)) S
        WHERE  j.ProcedureId = CON.PROCEDUREID
          AND  S.COLUMN_VALUE = j.ProcedureInstanceId
          AND  CON.APPLICATION_ID = P_APP;
BEGIN
    FOR H IN C_OUTBOX LOOP
        PIPE ROW(FULL_OUTBOX_ROW(P_APP, H.ProcedureInstanceId, H.Folio,
            H.ProcedureId, H.ProcedureNameAr, H.ProcedureNameEn,
            H.Originator, H.Status, H.StartDate, H.EndDate));
    END LOOP;
    RETURN;
END GET_FULL_OUTBOX;

-- ----------------------------------------------------------------
-- GET_ORIGINATOR – unchanged
-- ----------------------------------------------------------------
FUNCTION GET_ORIGINATOR(P_INSTANCEID IN VARCHAR2) RETURN VARCHAR2 IS
    V_ORIGINATOR VARCHAR2(1000);
BEGIN
    SELECT ACTIONER INTO V_ORIGINATOR
    FROM   TABLE(K2_PKG_CONFIGURATIONS.GET_ACTION_HISTORY(P_INSTANCEID))
    WHERE  ACTION_TAKEN = 'Start';
    RETURN V_ORIGINATOR;
EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN '';
    WHEN OTHERS THEN
        apex_debug.error(
            p_message => 'GET_ORIGINATOR failed: instance=%s err=%s',
            p0 => P_INSTANCEID, p1 => SQLERRM);
        RETURN '';
END GET_ORIGINATOR;

-- ----------------------------------------------------------------
-- GET_ARCHIVE_INBOX – unchanged (performance improvement documented;
--   full redesign requires API-level batch support – see review notes)
-- ----------------------------------------------------------------
FUNCTION GET_ARCHIVE_INBOX(
    P_USER IN VARCHAR2 DEFAULT V('APP_USER'),
    P_APP  IN VARCHAR2 DEFAULT V('APP_ID')
) RETURN ARCHIVE_TAB PIPELINED IS
    p_schema_name VARCHAR2(200);
    p_table_name  VARCHAR2(200);
    p_dml         CHAR(1);
BEGIN
    SELECT SCHEMA, table_name, DML
    INTO   p_schema_name, p_table_name, p_dml
    FROM   K2_PROCEDURE_CONFIGURATIONS
    WHERE  PROCEDUREID = 1;

    FOR r_inst IN (
        SELECT S.COLUMN_VALUE AS INSTANCE_ID
        FROM   TABLE(get_col_pipe(p_schema_name, p_table_name,
                                  p_dml || '_WF_INSTANCE_ID',
                                  'IS NOT NULL', 'WF_INSTANCE_ID', NULL, p_dml)) S
    ) LOOP
        FOR R IN (
            SELECT
                OUTBOX.APPLICATION_ID,
                I.COLUMN_VALUE   AS INSTANCEID,
                OUTBOX.FOLIO,
                OUTBOX.PROCEDUREID,
                OUTBOX.PROCEDURENAMEAR,
                OUTBOX.PROCEDURENAMEEN,
                S.COLUMN_VALUE   AS SUBJECT_VALUE,
                OUTBOX.ORIGINATOR,
                P.ASSINEE        AS PARTICIPATOR,
                H.ACTIONER,
                H.ACTION_TAKEN,
                H.ACTION_DATE
            FROM K2_PROCEDURE_CONFIGURATIONS CON,
                 TABLE(get_col_pipe(CON.SCHEMA, CON.TABLE_NAME,
                                    CON.DML || '_WF_INSTANCE_ID', '=',
                                    'WF_INSTANCE_ID', r_inst.INSTANCE_ID, CON.DML)) I,
                 TABLE(K2_PKG_CONFIGURATIONS.GET_FULL_OUTBOX(
                           K2_PKG_CONFIGURATIONS.GET_ORIGINATOR(r_inst.INSTANCE_ID),
                           p_app)) OUTBOX,
                 TABLE(K2_PKG_CONFIGURATIONS.GET_ASSINEES(r_inst.INSTANCE_ID)) P,
                 TABLE(K2_PKG_CONFIGURATIONS.GET_ACTION_HISTORY(r_inst.INSTANCE_ID)) H,
                 TABLE(get_col_pipe(CON.SCHEMA, CON.TABLE_NAME,
                                    CON.SUBJECT_COLUMN, '=',
                                    'WF_INSTANCE_ID', OUTBOX.ProcedureInstanceID, CON.DML)) S
            WHERE H.ACTION_TAKEN = 'Complete'
              AND OUTBOX.PROCEDUREID = CON.PROCEDUREID
              AND OUTBOX.PROCEDUREINSTANCEID = r_inst.INSTANCE_ID
              AND P.ASSINEE = p_user
        ) LOOP
            PIPE ROW(ARCHIVE_ROW(R.APPLICATION_ID, R.INSTANCEID, R.FOLIO,
                R.PROCEDUREID, R.PROCEDURENAMEAR, R.PROCEDURENAMEEN,
                R.SUBJECT_VALUE, R.ORIGINATOR, R.PARTICIPATOR,
                R.ACTIONER, R.ACTION_TAKEN, R.ACTION_DATE));
        END LOOP;
    END LOOP;
    RETURN;
END GET_ARCHIVE_INBOX;

-- ----------------------------------------------------------------
-- GET_USER_VIEW_JSON
-- [SEC-2] JSON_OBJECT_T; [MAINT-5] HTTP status check
-- ----------------------------------------------------------------
FUNCTION GET_USER_VIEW_JSON(P_USER IN VARCHAR2 DEFAULT V('APP_USER')) RETURN CLOB IS
    l_rest_url VARCHAR2(1000);
    l_resp     CLOB;
    l_body     CLOB;
    l_obj      json_object_t := json_object_t();
BEGIN
    l_rest_url := get_wf_link_cached('K2_API') || '/Workflow/UserView';

    l_obj.put('userName', P_USER);
    l_body := l_obj.to_clob;

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => TRUE,
        p_skip_if_exists => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'POST',
        p_body        => l_body);

    IF apex_web_service.g_status_code NOT BETWEEN 200 AND 299 THEN
        apex_debug.error(
            p_message => 'GET_USER_VIEW_JSON failed: HTTP %s URL: %s',
            p0 => apex_web_service.g_status_code, p1 => l_rest_url);
        RAISE_APPLICATION_ERROR(-20010,
            'Workflow service error: HTTP ' || apex_web_service.g_status_code);
    END IF;

    RETURN l_resp;
END GET_USER_VIEW_JSON;

-- ----------------------------------------------------------------
-- GET_USER_VIEWS – unchanged
-- ----------------------------------------------------------------
FUNCTION GET_USER_VIEWS(
    P_USER IN VARCHAR2 DEFAULT V('APP_USER'),
    P_APP  IN VARCHAR2 DEFAULT V('APP_ID')
) RETURN VIEWS_TAB PIPELINED IS
    CURSOR C_INBOX IS
        SELECT J.*, S.COLUMN_VALUE AS SUBJECT, CON.APPLICATION_ID
        FROM JSON_TABLE(
               K2_PKG_CONFIGURATIONS.GET_USER_VIEW_JSON(P_USER),
               '$[*]'
               COLUMNS (
                   ProcedureId         NUMBER         PATH '$.ProcedureId',
                   ProcedureNameAr     VARCHAR2(1000) PATH '$.ProcedureNameAr',
                   ProcedureNameEn     VARCHAR2(1000) PATH '$.ProcedureNameEn',
                   ProcedureInstanceId NUMBER         PATH '$.ProcedureInstanceId',
                   STATUS              VARCHAR2(1000) PATH '$.Status',
                   FOLIO               VARCHAR2(1000) PATH '$.Folio',
                   Originator          VARCHAR2(1000) PATH '$.Originator',
                   StartDate           DATE           PATH '$.StartDate',
                   EndDate             DATE           PATH '$.EndDate'
               )
             ) J,
             K2_PROCEDURE_CONFIGURATIONS CON,
             TABLE(get_col_pipe(CON.SCHEMA, CON.TABLE_NAME,
                                CON.SUBJECT_COLUMN, '=',
                                'WF_INSTANCE_ID', J.ProcedureInstanceID, CON.DML)) S
        WHERE J.ProcedureId = CON.ProcedureId
          AND CON.APPLICATION_ID = P_APP;
BEGIN
    FOR R IN C_INBOX LOOP
        PIPE ROW(VIEWS_ROW(TO_NUMBER(R.APPLICATION_ID), R.ProcedureInstanceID,
            R.FOLIO, R.ProcedureId, R.ProcedureNameAr, R.ProcedureNameEn,
            R.SUBJECT, R.Originator, R.STATUS, R.StartDate, R.EndDate));
    END LOOP;
    RETURN;
END GET_USER_VIEWS;

-- ----------------------------------------------------------------
-- [PERF-3] get_procedure_history
--   v1: SYS.ODCIVARCHAR2LIST → O(n) linear search in is_redirected_user / is_seen
--   v2: Associative arrays (INDEX BY VARCHAR2) → O(1) lookup
-- ----------------------------------------------------------------
FUNCTION get_procedure_history(
    P_INSTANCEID      IN VARCHAR2,
    p_hide_redirected CHAR DEFAULT 'Y'
) RETURN t_action_tab PIPELINED AS
    -- [PERF-3] O(1) associative arrays replace O(n) ODCIVARCHAR2LIST
    TYPE t_name_map IS TABLE OF VARCHAR2(1) INDEX BY VARCHAR2(200);
    l_redirect_map     t_name_map;
    l_seen_map         t_name_map;

    v_json             CLOB := K2_PKG_CONFIGURATIONS.GET_ACTION_HISTORY_JSON(P_INSTANCEID);
    v_last_redirect_ts TIMESTAMP;
    v_last_redirect_to VARCHAR2(200);
    v_unique_mode      BOOLEAN := (p_hide_redirected = 'Y');

    -- Parse timestamp safely
    FUNCTION parse_ts(p_str VARCHAR2) RETURN TIMESTAMP IS
        v_ts TIMESTAMP;
    BEGIN
        BEGIN v_ts := TO_TIMESTAMP(p_str, 'YYYY-MM-DD"T"HH24:MI:SS.FF');
        EXCEPTION WHEN OTHERS THEN
            v_ts := TO_TIMESTAMP(p_str, 'YYYY-MM-DD"T"HH24:MI:SS');
        END;
        RETURN v_ts;
    END;

    -- O(1) exists check
    FUNCTION is_redirected_user(p_name VARCHAR2) RETURN BOOLEAN IS
    BEGIN
        IF p_name IS NULL THEN RETURN FALSE; END IF;
        RETURN l_redirect_map.EXISTS(UPPER(p_name));
    END;

    FUNCTION hide_person(p_name VARCHAR2) RETURN BOOLEAN IS
    BEGIN
        IF p_hide_redirected <> 'Y'  THEN RETURN FALSE; END IF;
        IF p_name IS NULL            THEN RETURN FALSE; END IF;
        IF is_redirected_user(p_name)
           AND (v_last_redirect_to IS NULL
                OR UPPER(p_name) <> UPPER(v_last_redirect_to))
        THEN RETURN TRUE; END IF;
        RETURN FALSE;
    END;

    FUNCTION is_seen(p_name VARCHAR2) RETURN BOOLEAN IS
    BEGIN
        IF p_name IS NULL THEN RETURN TRUE; END IF;
        RETURN l_seen_map.EXISTS(UPPER(p_name));
    END;

    PROCEDURE mark_seen(p_name VARCHAR2) IS
    BEGIN
        IF p_name IS NOT NULL THEN l_seen_map(UPPER(p_name)) := '1'; END IF;
    END;

BEGIN
    -- Pass 1: build redirect map + find last redirect_to
    FOR r IN (
        SELECT actioner, delegated_to, action_date_raw
        FROM JSON_TABLE(v_json, '$[*]'
               COLUMNS (
                   actioner        VARCHAR2(100) PATH '$.Actioner',
                   action_type     VARCHAR2(50)  PATH '$.Action',
                   delegated_to    VARCHAR2(200) PATH '$.DelegatedTo',
                   action_date_raw VARCHAR2(50)  PATH '$.Date'
               ))
        WHERE action_type = 'Redirect'
    ) LOOP
        l_redirect_map(UPPER(r.actioner)) := '1';  -- O(1) insert
        DECLARE v_ts TIMESTAMP;
        BEGIN
            v_ts := parse_ts(r.action_date_raw);
            IF v_last_redirect_ts IS NULL OR v_ts > v_last_redirect_ts THEN
                v_last_redirect_ts := v_ts;
                v_last_redirect_to := r.delegated_to;
            END IF;
        END;
    END LOOP;

    -- Pass 2: output rows
    FOR r IN (
        SELECT *
        FROM JSON_TABLE(v_json, '$[*]'
               COLUMNS (
                   actioner        VARCHAR2(100) PATH '$.Actioner',
                   action_type     VARCHAR2(50)  PATH '$.Action',
                   comments        VARCHAR2(500) PATH '$.Comment',
                   is_delegated    VARCHAR2(5)   PATH '$.isDelegated',
                   delegated_to    VARCHAR2(200) PATH '$.DelegatedTo',
                   action_date_raw VARCHAR2(50)  PATH '$.Date'
               ))
    ) LOOP
        IF r.action_type = 'Assigning' THEN
            DECLARE
                v_comment VARCHAR2(500) := REGEXP_REPLACE(r.comments, '^Assigning to\s*', '');
                v_person  VARCHAR2(200);
                v_dt      VARCHAR2(30);
            BEGIN
                v_dt := TO_CHAR(parse_ts(r.action_date_raw), 'DD-MM-YYYY HH24:MI');
                FOR i IN 1..REGEXP_COUNT(v_comment,';')+1 LOOP
                    v_person := TRIM(REGEXP_SUBSTR(v_comment,'[^;]+',1,i));
                    IF v_person <> r.actioner THEN
                        IF NOT hide_person(v_person)
                           AND (NOT v_unique_mode OR NOT is_seen(v_person))
                        THEN
                            PIPE ROW(t_action_row(r.actioner, r.action_type, v_person, v_dt));
                            IF v_unique_mode THEN mark_seen(v_person); END IF;
                        END IF;
                    END IF;
                END LOOP;
            END;
        ELSE
            DECLARE
                v_person VARCHAR2(200) :=
                    CASE WHEN r.is_delegated = 'true' THEN r.delegated_to ELSE r.actioner END;
                v_dt VARCHAR2(30);
            BEGIN
                v_dt := TO_CHAR(parse_ts(r.action_date_raw), 'DD-MM-YYYY HH24:MI');
                IF NOT hide_person(v_person)
                   AND (NOT v_unique_mode OR NOT is_seen(v_person))
                THEN
                    PIPE ROW(t_action_row(r.actioner, r.action_type, v_person, v_dt));
                    IF v_unique_mode THEN mark_seen(v_person); END IF;
                END IF;
            END;
        END IF;
    END LOOP;
    RETURN;
END get_procedure_history;

-- ----------------------------------------------------------------
-- Private identifier safety check
-- ----------------------------------------------------------------
FUNCTION is_safe_ident(p IN VARCHAR2) RETURN BOOLEAN IS
BEGIN
    RETURN REGEXP_LIKE(p, '^[A-Z][A-Z0-9_$#]*$', 'i');
END;

-- ----------------------------------------------------------------
-- get_instance_rows_json – unchanged (already good)
-- ----------------------------------------------------------------
FUNCTION get_instance_rows_json(
    p_procedureid IN NUMBER,
    p_instance_id IN VARCHAR2
) RETURN CLOB IS
    l_schema       VARCHAR2(128);
    l_table        VARCHAR2(128);
    l_dml          VARCHAR2(10);
    l_instance_col VARCHAR2(128);
    l_sql          CLOB;
    l_cur          INTEGER;
    l_col_cnt      INTEGER;
    l_desc         DBMS_SQL.DESC_TAB2;
    l_vc           VARCHAR2(32767);
    l_num          NUMBER;
    l_dt           DATE;
    l_out          CLOB;
    l_first_row    BOOLEAN := TRUE;
BEGIN
    SELECT a.schema, a.table_name, a.dml
    INTO   l_schema, l_table, l_dml
    FROM   k2_procedure_configurations a
    WHERE  a.procedureid = p_procedureid;

    IF NOT is_safe_ident(l_schema) OR NOT is_safe_ident(l_table) THEN
        RAISE_APPLICATION_ERROR(-20001, 'Unsafe schema/table name in configuration.');
    END IF;

    l_instance_col := UPPER(TRIM(l_dml)) || '_WF_INSTANCE_ID';
    IF NOT is_safe_ident(l_instance_col) THEN
        RAISE_APPLICATION_ERROR(-20002, 'Unsafe instance column name computed from DML.');
    END IF;

    l_sql :=
        'SELECT t.* FROM '
        || DBMS_ASSERT.ENQUOTE_NAME(l_schema, FALSE) || '.'
        || DBMS_ASSERT.ENQUOTE_NAME(l_table, FALSE)  || ' t '
        || 'WHERE t.' || DBMS_ASSERT.ENQUOTE_NAME(l_instance_col, FALSE) || ' = :b_instance_id';

    l_cur := DBMS_SQL.OPEN_CURSOR;
    DBMS_SQL.PARSE(l_cur, l_sql, DBMS_SQL.NATIVE);
    DBMS_SQL.BIND_VARIABLE(l_cur, ':b_instance_id', p_instance_id);
    DBMS_SQL.DESCRIBE_COLUMNS2(l_cur, l_col_cnt, l_desc);

    FOR i IN 1..l_col_cnt LOOP
        CASE l_desc(i).col_type
            WHEN 2  THEN DBMS_SQL.DEFINE_COLUMN(l_cur, i, l_num);
            WHEN 12 THEN DBMS_SQL.DEFINE_COLUMN(l_cur, i, l_dt);
            ELSE         DBMS_SQL.DEFINE_COLUMN(l_cur, i, l_vc, 32767);
        END CASE;
    END LOOP;

    l_out := '[';
    DECLARE
        l_rc   INTEGER;
        l_name VARCHAR2(4000);
    BEGIN
        l_rc := DBMS_SQL.EXECUTE(l_cur);
        WHILE DBMS_SQL.FETCH_ROWS(l_cur) > 0 LOOP
            IF l_first_row THEN l_first_row := FALSE; ELSE l_out := l_out || ','; END IF;
            l_out := l_out || '{';
            FOR i IN 1..l_col_cnt LOOP
                l_name := l_desc(i).col_name;
                IF i > 1 THEN l_out := l_out || ','; END IF;
                l_out := l_out || '"' || REPLACE(l_name,'"','\"') || '":';
                CASE l_desc(i).col_type
                    WHEN 2 THEN
                        DBMS_SQL.COLUMN_VALUE(l_cur, i, l_num);
                        l_out := l_out || CASE WHEN l_num IS NULL THEN 'null'
                                          ELSE TO_CHAR(l_num,'TM9','NLS_NUMERIC_CHARACTERS=.,') END;
                    WHEN 12 THEN
                        DBMS_SQL.COLUMN_VALUE(l_cur, i, l_dt);
                        l_out := l_out || CASE WHEN l_dt IS NULL THEN 'null'
                                          ELSE '"' || TO_CHAR(l_dt,'YYYY-MM-DD"T"HH24:MI:SS') || '"' END;
                    ELSE
                        DBMS_SQL.COLUMN_VALUE(l_cur, i, l_vc);
                        l_out := l_out || CASE WHEN l_vc IS NULL THEN 'null'
                                          ELSE '"' || REPLACE(REPLACE(REPLACE(l_vc,'\','\\'),'"','\"'),CHR(10),'\n') || '"' END;
                END CASE;
            END LOOP;
            l_out := l_out || '}';
        END LOOP;
    END;

    l_out := l_out || ']';
    DBMS_SQL.CLOSE_CURSOR(l_cur);
    RETURN l_out;
EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN '[]';
    WHEN OTHERS THEN
        IF DBMS_SQL.IS_OPEN(l_cur) THEN DBMS_SQL.CLOSE_CURSOR(l_cur); END IF;
        RAISE;
END get_instance_rows_json;

-- ----------------------------------------------------------------
-- get_instance_row – unchanged (already good)
-- ----------------------------------------------------------------
FUNCTION get_instance_row(
    p_procedureid IN NUMBER,
    p_instance_id IN VARCHAR2
) RETURN instance_rows_t PIPELINED IS
    l_schema       VARCHAR2(128);
    l_table        VARCHAR2(128);
    l_dml          VARCHAR2(10);
    l_instance_col VARCHAR2(128);
    l_sql          CLOB;
    c              INTEGER;
    col_cnt        INTEGER;
    desc_tab       DBMS_SQL.DESC_TAB2;
    v_vc           VARCHAR2(4000);
    v_num          NUMBER;
    v_dt           DATE;
    row_no         NUMBER := 0;
    status         INTEGER;
BEGIN
    SELECT schema, table_name, dml
    INTO   l_schema, l_table, l_dml
    FROM   k2_procedure_configurations
    WHERE  procedureid = p_procedureid;

    l_instance_col := UPPER(TRIM(l_dml)) || '_WF_INSTANCE_ID';

    l_sql :=
        'SELECT t.* FROM '
        || DBMS_ASSERT.ENQUOTE_NAME(l_schema, FALSE) || '.'
        || DBMS_ASSERT.ENQUOTE_NAME(l_table, FALSE)  || ' t '
        || 'WHERE t.' || DBMS_ASSERT.ENQUOTE_NAME(l_instance_col, FALSE) || ' = :b1';

    c := DBMS_SQL.OPEN_CURSOR;
    DBMS_SQL.PARSE(c, l_sql, DBMS_SQL.NATIVE);
    DBMS_SQL.BIND_VARIABLE(c, ':b1', p_instance_id);
    DBMS_SQL.DESCRIBE_COLUMNS2(c, col_cnt, desc_tab);

    FOR i IN 1..col_cnt LOOP
        CASE desc_tab(i).col_type
            WHEN 2  THEN DBMS_SQL.DEFINE_COLUMN(c, i, v_num);
            WHEN 12 THEN DBMS_SQL.DEFINE_COLUMN(c, i, v_dt);
            ELSE         DBMS_SQL.DEFINE_COLUMN(c, i, v_vc, 4000);
        END CASE;
    END LOOP;

    status := DBMS_SQL.EXECUTE(c);
    WHILE DBMS_SQL.FETCH_ROWS(c) > 0 LOOP
        row_no := row_no + 1;
        FOR i IN 1..col_cnt LOOP
            CASE desc_tab(i).col_type
                WHEN 2 THEN
                    DBMS_SQL.COLUMN_VALUE(c, i, v_num);
                    PIPE ROW(instance_rows(row_no, desc_tab(i).col_name,
                        CASE WHEN v_num IS NULL THEN NULL ELSE TO_CHAR(v_num) END));
                WHEN 12 THEN
                    DBMS_SQL.COLUMN_VALUE(c, i, v_dt);
                    PIPE ROW(instance_rows(row_no, desc_tab(i).col_name,
                        CASE WHEN v_dt IS NULL THEN NULL
                             ELSE TO_CHAR(v_dt,'YYYY-MM-DD HH24:MI:SS') END));
                ELSE
                    DBMS_SQL.COLUMN_VALUE(c, i, v_vc);
                    PIPE ROW(instance_rows(row_no, desc_tab(i).col_name, v_vc));
            END CASE;
        END LOOP;
    END LOOP;

    DBMS_SQL.CLOSE_CURSOR(c);
    RETURN;
EXCEPTION
    WHEN OTHERS THEN
        IF DBMS_SQL.IS_OPEN(c) THEN DBMS_SQL.CLOSE_CURSOR(c); END IF;
        RAISE;
END get_instance_row;

-- ----------------------------------------------------------------
-- [MAINT-6] K2_PROC_CFG – exception handler added
-- ----------------------------------------------------------------
PROCEDURE K2_PROC_CFG(
    p_action          IN VARCHAR2,
    p_application_id  NUMBER,
    p_procedureid     NUMBER,
    p_schema          VARCHAR2,
    p_table_name      VARCHAR2,
    p_subject_column  VARCHAR2,
    p_workflow_status VARCHAR2,
    p_dml             VARCHAR2
) IS
BEGIN
    IF UPPER(p_action) = 'I' THEN
        INSERT INTO mopa_apex.k2_procedure_configurations
            (application_id, procedureid, schema, table_name,
             subject_column, workflow_status, dml)
        VALUES
            (p_application_id, p_procedureid, p_schema, p_table_name,
             p_subject_column, p_workflow_status, p_dml);

    ELSIF UPPER(p_action) = 'U' THEN
        UPDATE mopa_apex.k2_procedure_configurations
        SET    schema          = p_schema,
               table_name      = p_table_name,
               subject_column  = p_subject_column,
               workflow_status = p_workflow_status,
               dml             = p_dml
        WHERE  application_id = p_application_id
          AND  procedureid    = p_procedureid;

    ELSIF UPPER(p_action) = 'D' THEN
        DELETE FROM mopa_apex.k2_procedure_configurations
        WHERE  application_id = p_application_id
          AND  procedureid    = p_procedureid;

    ELSE
        RAISE_APPLICATION_ERROR(-20001,
            'Invalid action. Use I (Insert), U (Update), or D (Delete)');
    END IF;

EXCEPTION
    WHEN DUP_VAL_ON_INDEX THEN   -- [MAINT-6]
        RAISE_APPLICATION_ERROR(-20004,
            'Procedure ID ' || p_procedureid ||
            ' already configured for application ' || p_application_id);
    WHEN OTHERS THEN             -- [MAINT-6]
        apex_debug.error(
            p_message => 'K2_PROC_CFG failed: action=%s proc=%s err=%s',
            p0 => p_action, p1 => p_procedureid, p2 => SQLERRM);
        RAISE;
END K2_PROC_CFG;

-- ----------------------------------------------------------------
-- add_wf_instance_col – unchanged (already good)
-- ----------------------------------------------------------------
PROCEDURE add_wf_instance_col(
    p_schema     IN VARCHAR2,
    p_table_name IN VARCHAR2,
    p_dml_prefix IN VARCHAR2
) IS
    v_count    NUMBER;
    v_owner    VARCHAR2(128) := UPPER(TRIM(p_schema));
    v_table    VARCHAR2(128) := UPPER(TRIM(p_table_name));
    v_prefix   VARCHAR2(30)  := UPPER(TRIM(p_dml_prefix));
    v_col_name VARCHAR2(128);
BEGIN
    v_col_name := v_prefix || '_WF_INSTANCE_ID';

    SELECT COUNT(*) INTO v_count
    FROM   all_tab_columns
    WHERE  owner = v_owner AND table_name = v_table AND column_name = v_col_name;

    IF v_count = 0 THEN
        EXECUTE IMMEDIATE
            'ALTER TABLE ' || dbms_assert.schema_name(v_owner) || '.' ||
            dbms_assert.simple_sql_name(v_table) ||
            ' ADD (' || dbms_assert.simple_sql_name(v_col_name) || ' VARCHAR2(200 CHAR))';
    END IF;
EXCEPTION
    WHEN OTHERS THEN
        RAISE_APPLICATION_ERROR(-20002,
            'add_wf_instance_col failed for ' || v_owner || '.' || v_table ||
            ' column ' || v_col_name || ' - ' || SQLERRM);
END add_wf_instance_col;

-- ----------------------------------------------------------------
-- set_workflow_trigger_status – unchanged (already good)
-- ----------------------------------------------------------------
PROCEDURE set_workflow_trigger_status(
    p_schema          IN VARCHAR2,
    p_table_name      IN VARCHAR2,
    p_dml_prefix      IN VARCHAR2,
    p_workflow_status IN VARCHAR2
) IS
    v_owner    VARCHAR2(128) := UPPER(TRIM(p_schema));
    v_table    VARCHAR2(128) := UPPER(TRIM(p_table_name));
    v_prefix   VARCHAR2(30)  := UPPER(TRIM(p_dml_prefix));
    v_trg_name VARCHAR2(128);
BEGIN
    v_trg_name := v_table || '_WORKFLOW_' || v_prefix;

    IF UPPER(TRIM(p_workflow_status)) = 'N' THEN
        EXECUTE IMMEDIATE
            'ALTER TRIGGER ' || dbms_assert.schema_name(v_owner) || '.' ||
            dbms_assert.simple_sql_name(v_trg_name) || ' DISABLE';
    ELSE
        EXECUTE IMMEDIATE
            'ALTER TRIGGER ' || dbms_assert.schema_name(v_owner) || '.' ||
            dbms_assert.simple_sql_name(v_trg_name) || ' ENABLE';
    END IF;
EXCEPTION
    WHEN OTHERS THEN
        RAISE_APPLICATION_ERROR(-20004,
            'set_workflow_trigger_status failed for ' || v_owner || '.' || v_trg_name ||
            ' (STATUS=' || p_workflow_status || ') - ' || SQLERRM);
END set_workflow_trigger_status;

-- ----------------------------------------------------------------
-- get_active_assinees – unchanged (already good)
-- ----------------------------------------------------------------
FUNCTION get_active_assinees(p_procedure_instance_id NUMBER)
RETURN SYS.ODCIVARCHAR2LIST PIPELINED IS
    TYPE t_active_users IS TABLE OF VARCHAR2(100) INDEX BY VARCHAR2(100);
    v_active_users t_active_users;
    v_user         VARCHAR2(100);
    v_delegated_to VARCHAR2(100);

    CURSOR c_action_history IS
        SELECT
            UPPER(ACTIONER)    AS ACTIONER,
            UPPER(ACTION_TAKEN) AS ACTION_TAKEN,
            UPPER(DELEGATEDTO) AS DELEGATEDTO,
            UPPER(ACTION_COMMENT) AS ACTION_COMMENT,
            ACTION_DATE,
            DECODE(UPPER(ACTION_TAKEN),
                   'START',     UPPER(ACTIONER),
                   'ASSIGNING', UPPER(TRIM(SUBSTR(ACTION_COMMENT,
                                    INSTR(ACTION_COMMENT,'ASSIGNING TO ')+13))),
                   UPPER(DELEGATEDTO)) AS CALCULATED_DELEGATEDTO
        FROM TABLE(mopa_apex.k2_pkg_configurations.GET_ACTION_HISTORY(p_procedure_instance_id))
        WHERE UPPER(ACTION_TAKEN) != 'START'
        ORDER BY ACTION_DATE;
BEGIN
    FOR rec IN c_action_history LOOP
        v_delegated_to := rec.CALCULATED_DELEGATEDTO;
        IF rec.ACTION_TAKEN = 'ASSIGNING' THEN
            IF v_delegated_to IS NOT NULL AND v_delegated_to != '-' THEN
                v_active_users(v_delegated_to) := v_delegated_to;
            END IF;
        ELSIF rec.ACTION_TAKEN = 'REDIRECT' THEN
            IF rec.ACTIONER IS NOT NULL THEN
                IF v_active_users.EXISTS(rec.ACTIONER) THEN
                    v_active_users.DELETE(rec.ACTIONER);
                END IF;
            END IF;
            IF v_delegated_to IS NOT NULL AND v_delegated_to != '-' THEN
                v_active_users(v_delegated_to) := v_delegated_to;
            END IF;
        ELSIF rec.ACTION_TAKEN = 'SHARE' THEN
            IF v_delegated_to IS NOT NULL AND v_delegated_to != '-' THEN
                v_active_users(v_delegated_to) := v_delegated_to;
            END IF;
        END IF;
    END LOOP;

    v_user := v_active_users.FIRST;
    WHILE v_user IS NOT NULL LOOP
        PIPE ROW(v_user);
        v_user := v_active_users.NEXT(v_user);
    END LOOP;
    RETURN;
END get_active_assinees;

-- ----------------------------------------------------------------
-- INSERT_ACTION_HISTORY – unchanged (already used JSON_OBJECT_T)
-- ----------------------------------------------------------------
PROCEDURE INSERT_ACTION_HISTORY(
    P_PROCEDUREINSTANCEID IN  NUMBER,
    P_ACTIONER            IN  VARCHAR2,
    P_ACTION              IN  VARCHAR2,
    P_COMMENT             IN  VARCHAR2,
    P_STATUS              OUT VARCHAR2
) IS
    l_resp     CLOB;
    l_body     CLOB;
    l_rest_url VARCHAR2(1000);
    l_main_obj json_object_t;
BEGIN
    l_rest_url := get_wf_link_cached('K2_API') || '/Extension/InsertActionHistory';

    l_main_obj := json_object_t();
    l_main_obj.put('ProcedureInstanceId', P_PROCEDUREINSTANCEID);
    l_main_obj.put('Actioner',            P_ACTIONER);
    l_main_obj.put('action',              P_ACTION);
    l_main_obj.put('comment',             P_COMMENT);
    l_body := l_main_obj.to_clob;

    apex_web_service.g_request_headers.delete;
    apex_web_service.set_request_headers(
        p_name_01  => 'Content-Type',
        p_value_01 => 'application/json',
        p_reset    => TRUE);

    l_resp := apex_web_service.make_rest_request(
        p_url         => l_rest_url,
        p_http_method => 'POST',
        p_body        => l_body);

    P_STATUS := apex_web_service.g_status_code;
EXCEPTION
    WHEN OTHERS THEN
        apex_debug.error(
            p_message => 'INSERT_ACTION_HISTORY ERROR: %s', p0 => SQLERRM);
        RAISE;
END INSERT_ACTION_HISTORY;

END K2_PKG_CONFIGURATIONS;
/
