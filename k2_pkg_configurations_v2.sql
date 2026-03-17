-- ============================================================
-- Package Spec  : K2_PKG_CONFIGURATIONS  (Version 2)
-- Description   : K2 Workflow REST API integration for APEX 24.2
-- Changes v2    :
--   [SEC-1]  Removed G_WF_LINK / G_WF_NAME public globals
--            (mutable state unsafe in connection-pooled APEX env)
--   [SEC-2]  Removed RESULT_CACHE from GET_PROCEDURES_BY_USER
--            (RESULT_CACHE must not be used on REST-calling functions)
--   [SEC-3]  Removed duplicate TABLE_UPDATE procedure
--   [MAINT]  Parameter typo kept for backward compatibility:
--            P_SERAIL_NUMBER is preserved; callers need no change.
-- ============================================================
CREATE OR REPLACE PACKAGE K2_PKG_CONFIGURATIONS AS

    -- --------------------------------------------------------
    -- Lookup / Configuration helpers
    -- --------------------------------------------------------
    FUNCTION GET_WF_SERVER(P_SERVER IN VARCHAR2)
        RETURN VARCHAR2
        RESULT_CACHE;                          -- safe: pure DB lookup

    FUNCTION GET_PROCEDURES(
        P_CONTEXT IN VARCHAR2 DEFAULT NULL,
        P_USER    IN VARCHAR2 DEFAULT V('APP_USER')
    ) RETURN K2_PROCEDURE_TAB PIPELINED;

    FUNCTION GET_PROCEDURES_BY_USER(p_user IN VARCHAR2)
        RETURN VARCHAR2;                       -- [v2] RESULT_CACHE removed

    -- --------------------------------------------------------
    -- Inbox / Outbox / Views
    -- --------------------------------------------------------
    FUNCTION GET_INBOX_F(
        P_USER IN VARCHAR2 DEFAULT V('APP_USER')
    ) RETURN K2_INBOX_TAB_T PIPELINED;

    FUNCTION GET_INBOX(
        P_USER           IN VARCHAR2 DEFAULT V('APP_USER'),
        P_APPLICATION_ID IN NUMBER   DEFAULT V('APP_ID')
    ) RETURN INBOX_TAB PIPELINED;

    FUNCTION GET_ARCHIVE_INBOX(
        P_USER IN VARCHAR2 DEFAULT V('APP_USER'),
        P_APP  IN VARCHAR2 DEFAULT V('APP_ID')
    ) RETURN ARCHIVE_TAB PIPELINED;

    FUNCTION GET_USER_VIEW_JSON(
        P_USER IN VARCHAR2 DEFAULT V('APP_USER')
    ) RETURN CLOB;

    FUNCTION GET_USER_VIEWS(
        P_USER IN VARCHAR2 DEFAULT V('APP_USER'),
        P_APP  IN VARCHAR2 DEFAULT V('APP_ID')
    ) RETURN VIEWS_TAB PIPELINED;

    FUNCTION GET_OUTBOX_JSON(
        P_USER IN VARCHAR2 DEFAULT V('APP_USER')
    ) RETURN CLOB;

    FUNCTION GET_OUTBOX(
        P_USER IN VARCHAR2 DEFAULT V('APP_USER')
    ) RETURN OUTBOX_TAB_P PIPELINED;

    FUNCTION GET_APP_OUTBOX(
        P_USER IN VARCHAR2 DEFAULT V('APP_USER'),
        P_APP  IN VARCHAR2 DEFAULT V('APP_ID')
    ) RETURN OUTBOX_APP_TAB PIPELINED;

    FUNCTION GET_FULL_OUTBOX(
        P_USER IN VARCHAR2 DEFAULT V('APP_USER'),
        P_APP  IN VARCHAR2 DEFAULT V('APP_ID')
    ) RETURN FULL_OUTBOX_TAB PIPELINED;

    FUNCTION VIEW_PARTICIPATE_JSON(
        P_USER IN VARCHAR2 DEFAULT V('APP_USER')
    ) RETURN CLOB;

    FUNCTION VIEW_PARTICIPATE(
        P_USER IN VARCHAR2 DEFAULT V('APP_USER')
    ) RETURN PARTICIPATE_TAB PIPELINED;

    -- --------------------------------------------------------
    -- Procedure Instance operations
    -- --------------------------------------------------------
    FUNCTION GET_PROCEDURE_ITEMS(
        P_INSTANCEID IN VARCHAR2
    ) RETURN K2_PROCEDURE_ITEMS_TAB PIPELINED;

    FUNCTION GET_PROCEDURE_BY_INSTANCEID(
        P_INSTANCEID IN VARCHAR2
    ) RETURN CLOB;

    FUNCTION START_PROCEDURE_INSTANCE(
        P_BODY IN VARCHAR2
    ) RETURN VARCHAR2;

    PROCEDURE EXECUTE_PROCEDURE_INSTANCE_ACTION_P(
        P_USER                 IN  VARCHAR2,
        P_SERAIL_NUMBER        IN  VARCHAR2,
        P_ACTION               IN  VARCHAR2,
        P_COMMENT              IN  VARCHAR2,
        P_PROCEDURE_PARAMETERS IN  VARCHAR2,
        P_STATUS               OUT VARCHAR2
    );

    FUNCTION EXECUTE_INSTANCE_ACTION(
        p_user_name    IN VARCHAR2,
        p_serialNumber IN VARCHAR2,
        p_ActionList   IN VARCHAR2
    ) RETURN VARCHAR2;

    FUNCTION GO_TO_ACTIVITY(
        p_workflowGotoActivityInput IN VARCHAR2
    ) RETURN VARCHAR2;

    FUNCTION CANCEL_INSTANCE(
        P_USER          IN VARCHAR2,
        P_SERAIL_NUMBER IN VARCHAR2
    ) RETURN VARCHAR2;

    FUNCTION TERMINATE_INSTANCE_BY_ORIGINATOR(
        P_USER               IN VARCHAR2,
        P_PROCESS_INSTANCEID IN VARCHAR2
    ) RETURN VARCHAR2;

    -- --------------------------------------------------------
    -- Action History
    -- --------------------------------------------------------
    FUNCTION GET_ACTION_HISTORY_JSON(
        P_INSTANCEID IN VARCHAR2
    ) RETURN CLOB;

    FUNCTION GET_ACTION_HISTORY(
        P_INSTANCEID IN VARCHAR2
    ) RETURN PROCEDURE_HISTORY_TAB PIPELINED;

    FUNCTION GET_ACTION_HISTORY_FULL(
        P_INSTANCEID IN VARCHAR2
    ) RETURN HISTORY_TAB PIPELINED;

    FUNCTION get_procedure_history(
        P_INSTANCEID      IN VARCHAR2,
        p_hide_redirected CHAR DEFAULT 'Y'
    ) RETURN t_action_tab PIPELINED;

    PROCEDURE INSERT_ACTION_HISTORY(
        P_PROCEDUREINSTANCEID IN  NUMBER,
        P_ACTIONER            IN  VARCHAR2,
        P_ACTION              IN  VARCHAR2,
        P_COMMENT             IN  VARCHAR2,
        P_STATUS              OUT VARCHAR2
    );

    -- --------------------------------------------------------
    -- Assignees / Actions
    -- --------------------------------------------------------
    FUNCTION GET_EXECUTOR(
        P_INSTANCEID IN VARCHAR2
    ) RETURN VARCHAR2;

    FUNCTION GET_ASSINEES_JSON(
        P_INSTANCEID IN VARCHAR2
    ) RETURN CLOB;

    FUNCTION GET_ASSINEES_USERS(
        P_INSTANCEID IN VARCHAR2
    ) RETURN VARCHAR2;

    FUNCTION GET_ASSINEES_NAMES(
        P_INSTANCEID IN VARCHAR2
    ) RETURN VARCHAR2;

    FUNCTION GET_ASSINEES(
        P_INSTANCEID IN VARCHAR2
    ) RETURN ASSINEE_TAB PIPELINED;

    FUNCTION get_active_assinees(
        p_procedure_instance_id NUMBER
    ) RETURN SYS.ODCIVARCHAR2LIST PIPELINED;

    FUNCTION GET_ACTIONS(
        P_USER       IN VARCHAR2 DEFAULT V('APP_USER'),
        P_INSTANCEID IN VARCHAR2
    ) RETURN ACTIONS_TAB_T PIPELINED;

    FUNCTION GET_ACTION_TABLES(
        P_USERNAME      IN VARCHAR2 DEFAULT V('APP_USER'),
        P_SERAIL_NUMBER IN VARCHAR2
    ) RETURN SYS.ODCIVARCHAR2LIST PIPELINED;

    -- --------------------------------------------------------
    -- Task routing
    -- --------------------------------------------------------
    FUNCTION TASK_REDIRECT(
        P_FROM_USER     IN VARCHAR2,
        P_TO_USER       IN VARCHAR2,
        P_SERAIL_NUMBER IN VARCHAR2,
        P_COMMENT       IN VARCHAR2
    ) RETURN VARCHAR2;

    FUNCTION TASK_SHARE(
        P_FROM_USER     IN VARCHAR2,
        P_TO_USER       IN VARCHAR2,
        P_SERAIL_NUMBER IN VARCHAR2,
        P_COMMENT       IN VARCHAR2
    ) RETURN VARCHAR2;

    FUNCTION TASK_UNSHARE(
        P_CURRENT_USERNAME IN VARCHAR2,
        P_REMOVED_USERNAME IN VARCHAR2,
        P_SERAIL_NUMBER    IN VARCHAR2
    ) RETURN VARCHAR2;

    -- --------------------------------------------------------
    -- User out-of-office
    -- --------------------------------------------------------
    FUNCTION SET_USER_IN_OFFICE(
        p_user_name IN VARCHAR2 DEFAULT V('APP_USER')
    ) RETURN VARCHAR2;

    FUNCTION SET_USER_OUT_OFFICE(
        P_USERNAME          IN VARCHAR2 DEFAULT V('APP_USER'),
        P_GENERAL_DELEGATE  IN VARCHAR2,
        P_DELEGATELIST      IN VARCHAR2,
        P_START_DATE        IN DATE,
        P_END_DATE          IN DATE
    ) RETURN VARCHAR2;

    -- --------------------------------------------------------
    -- Originator / Name helpers
    -- --------------------------------------------------------
    FUNCTION GET_INITIATOR_NAME(
        P_USER_NAME IN VARCHAR2
    ) RETURN VARCHAR2;

    FUNCTION GET_ORIGINATOR(
        P_INSTANCEID IN VARCHAR2
    ) RETURN VARCHAR2;

    -- --------------------------------------------------------
    -- Inbox by user (raw JSON)
    -- --------------------------------------------------------
    FUNCTION GET_INBOX_BY_USER(
        p_user IN VARCHAR2
    ) RETURN CLOB;

    FUNCTION GET_INBOX_BY_USER_2(
        p_user IN VARCHAR2
    ) RETURN CLOB;

    -- --------------------------------------------------------
    -- Instance row inspection (DBMS_SQL-based)
    -- --------------------------------------------------------
    FUNCTION get_instance_rows_json(
        p_procedureid IN NUMBER,
        p_instance_id IN VARCHAR2
    ) RETURN CLOB;

    FUNCTION get_instance_row(
        p_procedureid IN NUMBER,
        p_instance_id IN VARCHAR2
    ) RETURN instance_rows_t PIPELINED;

    -- --------------------------------------------------------
    -- Dynamic DML (secured, v2)
    -- --------------------------------------------------------
    PROCEDURE DynamicUpdate(
        p_table_name  IN VARCHAR2,
        p_columns     IN VARCHAR2,
        p_values      IN VARCHAR2,
        p_conditions  IN VARCHAR2
    );
    -- NOTE: TABLE_UPDATE removed in v2 (was an exact duplicate of DynamicUpdate)

    -- --------------------------------------------------------
    -- Configuration / DDL management
    -- --------------------------------------------------------
    PROCEDURE K2_PROC_CFG(
        p_action          IN VARCHAR2,
        p_application_id  NUMBER,
        p_procedureid     NUMBER,
        p_schema          VARCHAR2,
        p_table_name      VARCHAR2,
        p_subject_column  VARCHAR2,
        p_workflow_status VARCHAR2,
        p_dml             VARCHAR2
    );

    PROCEDURE create_Procedure_trigger(
        p_schema      IN VARCHAR2,
        p_table_name  IN VARCHAR2,
        p_ProcedureID IN NUMBER,
        p_dml         IN VARCHAR2 DEFAULT 'I',
        p_prefix      IN VARCHAR2 DEFAULT 'WORKFLOW',
        p_timing      IN VARCHAR2 DEFAULT 'BEFORE'
    );

    PROCEDURE add_wf_instance_col(
        p_schema     IN VARCHAR2,
        p_table_name IN VARCHAR2,
        p_dml_prefix IN VARCHAR2
    );

    PROCEDURE set_workflow_trigger_status(
        p_schema          IN VARCHAR2,
        p_table_name      IN VARCHAR2,
        p_dml_prefix      IN VARCHAR2,
        p_workflow_status IN VARCHAR2
    );

    PROCEDURE GRANT_TABLE_ACCESS(
        p_schema_name IN VARCHAR2,
        p_table_name  IN VARCHAR2,
        p_grantee     IN VARCHAR2,
        p_privilege   IN VARCHAR2 DEFAULT 'UPDATE'
    );

END K2_PKG_CONFIGURATIONS;
/
