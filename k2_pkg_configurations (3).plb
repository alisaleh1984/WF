create or replace PACKAGE BODY           K2_PKG_CONFIGURATIONS 
 AS
-- In K2_PKG_CONFIGURATIONS package body (or a dedicated package like K2_WF_CLIENT)

g_wf_link_k2_api   varchar2(32767);
g_wf_link_inited   boolean := false;

function get_wf_link_cached(
  p_server_static_id in varchar2
) return varchar2
is
begin
  -- Cache once per DB session
  if not g_wf_link_inited or g_wf_link_k2_api is null then
    g_wf_link_k2_api := get_wf_server(p_server_static_id);

    if g_wf_link_k2_api is null then
      apex_debug.error(
        p_message => 'WF base URL is NULL for server static id=%s',
        p0        => p_server_static_id
      );
      raise_application_error(-20001, 'Workflow server base URL is not configured.');
    end if;

    g_wf_link_inited := true;
  end if;

  return g_wf_link_k2_api;
end get_wf_link_cached;


FUNCTION GET_WF_SERVER (P_SERVER IN VARCHAR2 )
RETURN VARCHAR2
RESULT_CACHE RELIES_ON (APEX_WORKSPACE_REMOTE_SERVERS)
IS
V_WF_LINK VARCHAR2(1000);
BEGIN
    SELECT BASE_URL 
    INTO V_WF_LINK
    FROM APEX_WORKSPACE_REMOTE_SERVERS 
    WHERE REMOTE_SERVER_STATIC_ID = P_SERVER ;
    RETURN V_WF_LINK;
EXCEPTION 
    WHEN NO_DATA_FOUND THEN
          apex_debug.error('Remote server configuration not found:  %s', sqlerrm);
        RETURN NULL;
        
    WHEN OTHERS THEN

         apex_debug.error('GET_WF_SERVER unexpected error for server %s', sqlerrm);
        -- Re-raise to propagate the error
        RAISE;
 END  GET_WF_SERVER;

 

FUNCTION GET_PROCEDURES_BY_USER ( p_user  IN VARCHAR2  )
RETURN VARCHAR2  RESULT_CACHE
IS
l_resp     CLOB;
l_rest_url VARCHAR2(1000) ;
BEGIN
IF K2_PKG_CONFIGURATIONS.G_WF_LINK IS NULL
THEN
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
 END IF; 

  l_rest_url :=  K2_PKG_CONFIGURATIONS.G_WF_LINK|| '/Workflow/GetProceduresByUser' ;



    -- clear existing headers while setting new ones.
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );

    -- Call the REST API. 
    l_resp := apex_web_service.make_rest_request(
    p_url => l_rest_url  ,
    p_http_method => 'POST',                             
    p_body =>  '{"userName": "'||p_user||'"}'  );
    
    -- return this list to use it as LOV . 
    RETURN TO_CHAR (l_resp)  ;

END GET_PROCEDURES_BY_USER;

function get_inbox_by_user_2(p_user in varchar2)
  return clob
is
  l_base_url  varchar2(32767);
  l_rest_url  varchar2(32767);
  l_body      clob;
  l_resp      clob;
begin
  l_base_url :=  'http://devapis.hhoffice.ae/gateway/diwanK2WorkflowAPIs/1.0/k2/workflow/getInboxByUser';

  -- Build JSON safely (APEX_JSON escapes correctly)
  apex_json.initialize_clob_output;
  apex_json.open_object;
  apex_json.write('userName', p_user);
  apex_json.close_object;
  l_body := apex_json.get_clob_output;
  apex_json.free_output;

  apex_web_service.set_request_headers(
    p_name_01        => 'Content-Type',
    p_value_01       => 'application/json',
    p_reset          => true,
    p_skip_if_exists => true
  );

  l_resp := apex_web_service.make_rest_request(
    p_url              => l_rest_url,
    p_http_method      => 'POST',
    p_body             => l_body,
    p_transfer_timeout => 30  -- adjust as needed
  );

  -- Optional: check status code for clearer errors
  if apex_web_service.g_status_code < 200 or apex_web_service.g_status_code >= 300 then
    apex_debug.error(
      p_message => 'WF Inbox call failed. status=%s reason=%s url=%s',
      p0        => apex_web_service.g_status_code,
      p1        => apex_web_service.g_reason_phrase,
      p2        => l_rest_url
    );
    raise_application_error(
      -20002,
      'Workflow service error: HTTP ' || apex_web_service.g_status_code
    );
  end if;

  return l_resp;

exception
  when others then
    apex_debug.error(
      p_message => 'GET_INBOX_BY_USER failed. user=%s url=%s err=%s',
      p0        => p_user,
      p1        => l_rest_url,
      p2        => sqlerrm
    );
    raise;
end get_inbox_by_user_2;


 FUNCTION GET_PROCEDURES(
    P_CONTEXT IN VARCHAR2 DEFAULT NULL,
    P_USER    IN VARCHAR2 DEFAULT V('APP_USER')
  ) RETURN K2_PROCEDURE_TAB PIPELINED
  IS
     l_json CLOB;
  TYPE t_proc_tab IS TABLE OF K2_PROCEDURE_ROW;
  l_procedures t_proc_tab;
BEGIN
  -- Single API call
  l_json := GET_PROCEDURES_BY_USER(P_USER);
  
  -- Bulk collect from JSON
  SELECT K2_PROCEDURE_ROW(
           ProcedureID,
           ProcedureNameEn,
           ProcedureNameAr)
  BULK COLLECT INTO l_procedures
  FROM JSON_TABLE(l_json, '$[*]'
         COLUMNS (
           ProcedureID NUMBER PATH '$.ProcedureID',
           ProcedureNameEn VARCHAR2(4000) PATH '$.ProcedureNameEn',
           ProcedureNameAr VARCHAR2(4000) PATH '$.ProcedureNameAr'
         ));
  
  -- Bulk pipe
  FOR i IN 1..l_procedures.COUNT LOOP
    PIPE ROW(l_procedures(i));
  END LOOP;
    RETURN;
  END GET_PROCEDURES;


 


FUNCTION  START_PROCEDURE_INSTANCE (P_BODY IN VARCHAR2)
RETURN  VARCHAR2
 IS
l_resp     CLOB;
l_obj JSON_OBJECT_T;
 l_rest_url VARCHAR2(1000) ;
BEGIN
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
  l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK|| '/Workflow/StartProcedureInstance' ;

  -- Check JSON is Valid  
 l_obj := JSON_OBJECT_T.parse(P_BODY);
    -- clear existing headers while setting new ones.
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',   
        p_reset          => true,
        p_skip_if_exists => true );

    -- Call the REST API. 
    l_resp := apex_web_service.make_rest_request(
              p_url => l_rest_url ,
              p_http_method => 'POST',                             
              p_body =>    P_BODY);
    IF apex_web_service.g_status_code = '200'
    then 
    RETURN TO_CHAR(l_resp)  ;
    else
    RETURN TO_CHAR('0')  ;
    END IF;

EXCEPTION WHEN OTHERS
THEN
APEX_DEBUG.LOG_MESSAGE(
    p_message => 'K2_PKG_CONFIGURATIONS.START_PROCEDURE_INSTANCE Invaled Json Body', 
    p_level => 1 );
 Return '1' ;
 END  START_PROCEDURE_INSTANCE;

PROCEDURE EXECUTE_PROCEDURE_INSTANCE_ACTION_P (
    P_USER                  IN VARCHAR2,
    P_SERAIL_NUMBER         IN VARCHAR2,
    P_ACTION                IN VARCHAR2,
    P_COMMENT               IN VARCHAR2,
    P_PROCEDURE_PARAMETERS  IN VARCHAR2,   -- JSON string (array)
    P_STATUS               OUT VARCHAR2
)
IS
    l_resp      CLOB;
    l_body      CLOB;
    l_rest_url  VARCHAR2(1000);

    l_main_obj  json_object_t;
    l_params    json_array_t;
BEGIN
    ------------------------------------------------------------------
    -- 1. Build URL
    ------------------------------------------------------------------
    K2_PKG_CONFIGURATIONS.G_WF_LINK := GET_WF_SERVER('K2_API');
    l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK ||'/workflow/ExecuteProcedureInstanceAction';

    ------------------------------------------------------------------
    -- 2. Create main JSON object
    ------------------------------------------------------------------
    l_main_obj := json_object_t();

    l_main_obj.put('userName',      P_USER);
    l_main_obj.put('serialNumber',  P_SERAIL_NUMBER);
    l_main_obj.put('action',        P_ACTION);
    l_main_obj.put('comment',       P_COMMENT);

    ------------------------------------------------------------------
    -- 3. Add workflow parameters
    -- P_PROCEDURE_PARAMETERS is a JSON string containing array:
    --  Example: 
    --      [ {"Name":"A", "Value":"1"}, {"Name":"B","Value":"2"} ]
    ------------------------------------------------------------------
    IF P_PROCEDURE_PARAMETERS IS NOT NULL THEN
        l_params := json_array_t.parse(P_PROCEDURE_PARAMETERS);
    ELSE
        l_params := json_array_t();   -- empty array
    END IF;

    l_main_obj.put('wokrflowParameters', l_params);

    ------------------------------------------------------------------
    -- 4. Convert Whole JSON to CLOB
    ------------------------------------------------------------------
    l_body := l_main_obj.to_clob;

    ------------------------------------------------------------------
    -- 5. Set headers for API call
    ------------------------------------------------------------------
    apex_web_service.g_request_headers.delete;

    apex_web_service.set_request_headers(
        p_name_01  => 'Content-Type',
        p_value_01 => 'application/json',
        p_reset    => TRUE
    );

    ------------------------------------------------------------------
    -- 6. Call REST API (PUT)
    ------------------------------------------------------------------
    l_resp := apex_web_service.make_rest_request(
                  p_url         => l_rest_url,
                  p_http_method => 'PUT',
                  p_body        => l_body );

    ------------------------------------------------------------------
    -- 7. Return status code
    ------------------------------------------------------------------
    P_STATUS := apex_web_service.g_status_code;
  
EXCEPTION
    WHEN OTHERS THEN
        APEX_DEBUG.LOG_MESSAGE(
            p_message => 'EXECUTE_PROCEDURE_INSTANCE_ACTION_P ERROR: ' || SQLERRM,
            p_level   => 1
        );
        P_STATUS := apex_web_service.g_status_code;

END EXECUTE_PROCEDURE_INSTANCE_ACTION_P;


 

FUNCTION EXECUTE_INSTANCE_ACTION (p_user_name    IN VARCHAR2,
                                   p_serialNumber  IN VARCHAR2,
                                   p_ActionList    IN VARCHAR2  )
 RETURN VARCHAR2
     IS
  l_resp     CLOB;
  l_body   CLOB;
 l_rest_url VARCHAR2(1000);
 l_obj JSON_OBJECT_T;
  begin
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
  l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK|| '/Workflow/ExecuteProcessAction' ;

    -- set Body
l_body := JSON_OBJECT ( 'userName' value p_user_name,
                        'serialNumber' value p_serialNumber,
                        'action' value p_ActionList  

);
  l_obj := JSON_OBJECT_T.parse(l_body);

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );
    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
          p_url => l_rest_url  ,
          p_http_method => 'PUT',                             
          p_body => l_body);
    IF apex_web_service.g_status_code = '200'
    then 
    return l_resp;
    else
    RETURN '1';
    END IF;

EXCEPTION WHEN OTHERS
THEN
APEX_DEBUG.LOG_MESSAGE(
    p_message => 'K2_PKG_CONFIGURATIONS.START_WORKFLOW_INSTANCE Invaled Json Body', 
    p_level => 1 );
     RETURN '0';

END EXECUTE_INSTANCE_ACTION;


FUNCTION GET_PROCEDURE_BY_INSTANCEID ( P_INSTANCEID  IN VARCHAR2  )
RETURN CLOB 
IS
  l_rest_url VARCHAR2(1000) ;
  l_resp     CLOB;
  begin
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
  l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK|| '/Workflow/GetProcedureInstanceById' ;
    -- clear existing headers while setting new ones.
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );

    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
  p_url => l_rest_url ,
  p_http_method => 'POST',                             
  p_body =>'{"ProcedureInstanceId": '||P_INSTANCEID||'}'
);

  RETURN   (l_resp)  ;

END GET_PROCEDURE_BY_INSTANCEID;

FUNCTION GET_ACTION_HISTORY_JSON ( P_INSTANCEID  IN VARCHAR2  )
RETURN CLOB 
IS
  l_rest_url VARCHAR2(1000) ;
  l_resp     CLOB;
  begin
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
  l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK|| '/Workflow/GetActionHistory' ;
    -- clear existing headers while setting new ones.
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );

    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
  p_url => l_rest_url ,
  p_http_method => 'POST',                             
  p_body =>'{"ProcedureInstanceId": '||P_INSTANCEID||'}'
);

  RETURN   (l_resp)  ;

END GET_ACTION_HISTORY_JSON;

FUNCTION GET_INBOX_BY_USER( p_user  IN VARCHAR2  )
RETURN CLOB 
     IS
  l_rest_url VARCHAR2(1000) ;
  l_resp     CLOB;
  begin
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
   l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK|| '/Workflow/GetInboxByUser' ;
    -- clear existing headers while setting new ones.
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );

    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
  p_url => l_rest_url ,
  p_http_method => 'POST',                             
  p_body =>  (' {"userName": "'||p_user||'"}')  );

  RETURN   (l_resp)  ;

END GET_INBOX_BY_USER;


 FUNCTION GET_ACTIONS( P_USER IN VARCHAR2 DEFAULT V('APP_USER')   ,P_INSTANCEID IN VARCHAR2    ) RETURN ACTIONS_TAB_T PIPELINED
  IS
    -- LOCAL RECORD FOR THE MAIN JSON_TABLE PROJECTION
    CURSOR C_ACTIONS IS
 
SELECT 
jt.action_pos AS ACTION_ORDER ,
jt."TaskSerialNumber" AS SERIAL_NUMBER ,  
jt."ActionCode" AS ACTION_CODE ,  
jt."ActionNameEn" AS ACTION_AR , 
jt."ActionNameAr"  AS ACTION_EN 

FROM  
     JSON_TABLE(   K2_PKG_CONFIGURATIONS.GET_INBOX_BY_USER(P_USER)
               FORMAT JSON,
       '$[*]'
       COLUMNS (
         "TaskSerialNumber"            VARCHAR2(4000) PATH '$.TaskSerialNumber',
         "ProcedureInstanceID"         NUMBER PATH '$.ProcedureInstanceID',
         NESTED PATH 'lax $.Actions[*]'
         COLUMNS (
           "ActionCode"     VARCHAR2(100) PATH '$.ActionCode' NULL ON ERROR,
           "ActionNameEn"     VARCHAR2(100) PATH '$.ActionNameEn' NULL ON ERROR,
           "ActionNameAr"     VARCHAR2(100) PATH '$.ActionNameAr' NULL ON ERROR,
            action_pos   FOR ORDINALITY
         )
       )
     ) jt
-- Optional filter like your example:
WHERE jt."ProcedureInstanceID" = P_INSTANCEID
ORDER BY action_order;
 
   BEGIN
    FOR R IN C_ACTIONS LOOP

      PIPE ROW (
        ACTIONS_ROW(
          R.ACTION_ORDER,
          P_USER,
          R.SERIAL_NUMBER,
          R.ACTION_CODE,
          R.ACTION_AR,
          R.ACTION_EN
        )
      );
    END LOOP;

    RETURN;
  END GET_ACTIONS;



FUNCTION  GET_INITIATOR_NAME (P_USER_NAME  IN VARCHAR2   ) RETURN VARCHAR2 IS 
V_FULL_NAME_A      VARCHAR2(2000) ;
BEGIN
SELECT FULL_NAME_A INTO  V_FULL_NAME_A
FROM PRODADMIN.EMP_MAIN_INFO
WHERE WINDOWS_USER_NAME =P_USER_NAME;

RETURN (V_FULL_NAME_A);
    EXCEPTION 
        WHEN NO_DATA_FOUND THEN
        RETURN (NULL);
        WHEN OTHERS THEN
    RAISE;

END GET_INITIATOR_NAME;

 FUNCTION GET_INBOX_F(
    P_USER    IN VARCHAR2 DEFAULT V('APP_USER')
  ) RETURN K2_INBOX_TAB_T PIPELINED
  IS
    -- LOCAL RECORD FOR THE MAIN JSON_TABLE PROJECTION
    CURSOR C_INBOX IS
      SELECT
        REPLACE(J.WORKFLOWNAME, '\', '\\')                          AS WORKFLOWNAME,
        J.INSTANCEID                                                AS INSTANCEID,
        J.TASKSERIALNUMBER                                          AS SERIALNO,
        J.STATUS                                                    AS STATUS,
        J.FOLIO                                                     AS FOLIO,
        NVL(K2_PKG_CONFIGURATIONS.GET_INITIATOR_NAME(J.INITIATOR),
        J.INITIATOR)                                                AS INITIATOR,
        J.INITIATIONDATE                                            AS INITIATIONDATE,
        J.TASKDISPLAYNAME                                           AS TASKDISPLAYNAME,
        J.TASKSTARTDATE                                             AS TASKSTARTDATE,
        J.WORKFLOWVIEWERLINK                                        AS WORKFLOWVIEWERLINK,
        J.WORKFLOWPARAMETER                                         AS WORKFLOWPARAMETER,
        J.WF_ACTIONS                                                AS WF_ACTIONS
      FROM JSON_TABLE(
             K2_PKG_CONFIGURATIONS.GET_INBOX_BY_USER(P_USER),
             '$[*]'
             COLUMNS (
               WORKFLOWNAME        VARCHAR2(4000)  PATH '$.WorkflowName',
               INSTANCEID          VARCHAR2(4000)  PATH '$.InstanceID',
               TASKSERIALNUMBER    VARCHAR2(4000)  PATH '$.TaskSerialNumber',
               STATUS              VARCHAR2(4000)  PATH '$.Status',
               FOLIO               VARCHAR2(4000)  PATH '$.Folio',
               INITIATOR           VARCHAR2(4000)  PATH '$.Initiator',
               TASKDISPLAYNAME      VARCHAR2(4000)  PATH '$.TaskDisplayName',
               INITIATIONDATE      VARCHAR2(4000)  PATH '$.InstanceInitiationDate',
               TASKSTARTDATE       VARCHAR2(4000)  PATH '$.TaskStartDate',
               WORKFLOWVIEWERLINK  VARCHAR2(4000)  PATH '$.WorkflowViewerLink',
               WORKFLOWPARAMETER   CLOB            FORMAT JSON PATH '$.WorkflowParameter',
               WF_ACTIONS          CLOB            FORMAT JSON PATH '$.Actions'
             )
           ) J;

    L_ACTIONS   VARCHAR2(4000);
  BEGIN
    FOR R IN C_INBOX LOOP
      -- BUILD THE COMMA-SEPARATED ACTION LIST FROM THE PER-ROW ACTIONS JSON
      L_ACTIONS := NULL;
      IF R.WF_ACTIONS IS NOT NULL THEN
        BEGIN
          SELECT LISTAGG(X.ACTION, ',') WITHIN GROUP (ORDER BY X.ACTION)
            INTO L_ACTIONS
            FROM JSON_TABLE(
                   R.WF_ACTIONS, '$[*]'
                   COLUMNS ( ACTION VARCHAR2(4000) PATH '$.Action' )
                 ) X;
        EXCEPTION
          WHEN NO_DATA_FOUND THEN
            L_ACTIONS := NULL;
          WHEN OTHERS THEN
            -- DEFENSIVE: IF MALFORMED JSON, STILL RETURN THE ROW
            L_ACTIONS := NULL;
        END;
      END IF;

      PIPE ROW (
        K2_INBOX_ROW_O(
          R.WORKFLOWNAME,
          R.INSTANCEID,
          R.SERIALNO,
          R.STATUS,
          R.FOLIO,
          R.INITIATOR,
          R.INITIATIONDATE,
          R.TASKDISPLAYNAME,
          R.TASKSTARTDATE,
          R.WORKFLOWVIEWERLINK,
          R.WORKFLOWPARAMETER,
          L_ACTIONS
        )
      );
    END LOOP;

    RETURN;
  END GET_INBOX_F;

FUNCTION GET_INBOX(
    P_USER    IN VARCHAR2 DEFAULT V('APP_USER') ,P_APPLICATION_ID IN NUMBER DEFAULT V('APP_ID')   
  ) RETURN INBOX_TAB PIPELINED 
  IS
    -- LOCAL RECORD FOR THE MAIN JSON_TABLE PROJECTION
    CURSOR C_INBOX IS
      SELECT J.* ,S.COLUMN_VALUE AS SUBJECT
      FROM JSON_TABLE(
             K2_PKG_CONFIGURATIONS.GET_INBOX_BY_USER(P_USER),
             '$[*]'
             COLUMNS (
                 
               ProcedureId        NUMBER  PATH '$.ProcedureId',
               ProcedureNameAr    VARCHAR2(1000)  PATH '$.ProcedureNameAr',
               ProcedureNameEn    VARCHAR2(1000)  PATH '$.ProcedureNameEn',
               ProcedureInstanceID NUMBER  PATH '$.ProcedureInstanceID',
               TaskSerialNumber    VARCHAR2(1000)  PATH '$.TaskSerialNumber',
               STATUS              VARCHAR2(1000)  PATH '$.Status',
               FOLIO               VARCHAR2(1000)  PATH '$.Folio',
               Originator           VARCHAR2(1000)  PATH '$.Originator',
               InstanceInitiationDate     VARCHAR2(1000)  PATH '$.InstanceInitiationDate',
               TaskDisplayName      VARCHAR2(1000)  PATH '$.TaskDisplayName',
               TaskStartDate       VARCHAR2(1000)  PATH '$.TaskStartDate',
               WorkflowViewerLink  VARCHAR2(1000)  PATH '$.WorkflowViewerLink',
               Actions          CLOB            FORMAT JSON PATH '$.Actions',
               WorkflowParameter   CLOB        FORMAT JSON     PATH '$.WorkflowParameter'
             )
           ) J ,K2_PROCEDURE_CONFIGURATIONS CON 
,TABLE(get_col_pipe(CON.SCHEMA,CON.TABLE_NAME,CON.SUBJECT_COLUMN,'=', 'WF_INSTANCE_ID',J.ProcedureInstanceID ,CON.DML)) S
WHERE  J.PROCEDUREID   = CON.ProcedureId AND CON.APPLICATION_ID= P_APPLICATION_ID;

    L_ACTIONS   VARCHAR2(4000);
  BEGIN
    FOR R IN C_INBOX LOOP

      PIPE ROW (
         K2_INBOX_ROW(
               R.ProcedureId     ,
               R.ProcedureNameAr    ,
               R.ProcedureNameEn    ,
               R.ProcedureInstanceID ,
               R.SUBJECT,
               R.TaskSerialNumber    ,
               R.STATUS              ,
               R.FOLIO               ,
               R.Originator           ,
               R.InstanceInitiationDate     ,
               R.TaskDisplayName      ,
               R.TaskStartDate       ,
               R.WorkflowViewerLink  ,
               R.Actions         ,
               R.WorkflowParameter   
        )
      );
    END LOOP;

    RETURN;
  END GET_INBOX;


 


 FUNCTION GET_PROCEDURE_ITEMS(
     P_INSTANCEID    IN VARCHAR2 
  ) RETURN K2_PROCEDURE_ITEMS_TAB PIPELINED
  IS
    -- LOCAL RECORD FOR THE MAIN JSON_TABLE PROJECTION
    CURSOR C_PROCEDURE_ITEMS IS
  SELECT  *
                

FROM
    json_table( K2_PKG_CONFIGURATIONS.GET_PROCEDURE_BY_INSTANCEID   (P_INSTANCEID)  ,
               '$[*]'
               COLUMNS (
                   ProcedureInstanceId NUMBER PATH '$.ProcedureInstanceId',
                   Folio VARCHAR2(4000) PATH '$.Folio',
                   ProcedureId VARCHAR2(4000) PATH '$.ProcedureId',
                   ProcedureNameAr VARCHAR2(4000) PATH '$.ProcedureNameAr',
                   ProcedureNameEn VARCHAR2(4000) PATH '$.ProcedureNameEn',
                   Originator VARCHAR2(4000) PATH '$.Originator',
                   Status VARCHAR2(4000) PATH '$.Status',
                   StartDate VARCHAR2(4000) PATH '$.StartDate',
                   EndDate VARCHAR2(4000) PATH '$.EndDate' 
               )
    ) J;

  BEGIN
    FOR R IN C_PROCEDURE_ITEMS LOOP
    

      PIPE ROW (
        K2_PROCEDURE_ITEMS_ROW(
              R.ProcedureInstanceId       ,
              R.Folio               ,
              R.ProcedureId              ,
              R.ProcedureNameAr               ,
              R.ProcedureNameEn   ,
              R.Originator    ,
              R.Status       ,
              R.StartDate   ,
  R.EndDate      )
      );
    END LOOP;

    RETURN;
  END GET_PROCEDURE_ITEMS;





  FUNCTION GO_TO_ACTIVITY ( p_workflowGotoActivityInput  IN VARCHAR2  )
  RETURN VARCHAR2 
     IS
  l_rest_url VARCHAR2(1000) ;
  l_resp     CLOB;
  l_obj JSON_OBJECT_T;
  begin
  l_obj := JSON_OBJECT_T.parse(p_workflowGotoActivityInput);
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
  l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK || '/Workflow/GotoActivity' ;
    -- clear existing headers while setting new ones.
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );

    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
  p_url => l_rest_url ,
  p_http_method => 'PUT',                             
  p_body => p_workflowGotoActivityInput);

    IF apex_web_service.g_status_code = '200'
    then 
    RETURN TO_CHAR(l_resp)  ;
    else
    RETURN TO_CHAR('0')  ;
    END IF;

EXCEPTION WHEN OTHERS
THEN
APEX_DEBUG.LOG_MESSAGE(
    p_message => 'K2_PKG_CONFIGURATIONS.GO_TO_ACTIVITY Invaled Json Body', 
    p_level => 1 );
 Return '1' ;
END GO_TO_ACTIVITY;

FUNCTION CANCEL_INSTANCE  ( P_USER  IN VARCHAR2   ,P_SERAIL_NUMBER IN VARCHAR2  )
RETURN VARCHAR2 
     IS
 
  l_rest_url VARCHAR2(1000) ;
  l_resp     CLOB;
  l_BODY CLOB;
  l_obj JSON_OBJECT_T;
  begin
  l_BODY := '{"userName": "'||P_USER||'","serialNumber":  "'||P_SERAIL_NUMBER||'"}';
  l_obj := JSON_OBJECT_T.parse(l_BODY);
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
  l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK || '/Workflow/CancelInstance' ;
    -- clear existing headers while setting new ones.
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );

    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
  p_url => l_rest_url ,
  p_http_method => 'PUT',                             
  p_body => l_BODY);

    IF apex_web_service.g_status_code = '200'
    then 
    RETURN TO_CHAR(l_resp)  ;
    else
    RETURN TO_CHAR('0')  ;
    END IF;
  EXCEPTION WHEN OTHERS
THEN
APEX_DEBUG.LOG_MESSAGE(
    p_message => 'K2_PKG_CONFIGURATIONS.CANCEL_INSTANCE Invaled Json Body', 
    p_level => 1 );
 Return '1' ;  

END CANCEL_INSTANCE;

FUNCTION TERMINATE_INSTANCE_BY_ORIGINATOR  ( P_USER  IN VARCHAR2   ,P_PROCESS_INSTANCEID IN VARCHAR2   )
RETURN VARCHAR2 
     IS

  l_rest_url VARCHAR2(1000) ;
  l_resp     CLOB;
  l_BODY CLOB;
  l_obj JSON_OBJECT_T;
  begin
  l_BODY :=   '{"userName": "'||P_USER||'","procedureInstanceId":  "'||P_PROCESS_INSTANCEID||'"}';
  l_obj := JSON_OBJECT_T.parse(l_BODY);
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
  l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK || '/Workflow/TerminateInstanceByOriginator' ;
    -- clear existing headers while setting new ones.
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );

    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
  p_url => l_rest_url ,
  p_http_method => 'PUT',                             
  p_body => l_BODY);

    IF apex_web_service.g_status_code = '200'
    then 
    RETURN TO_CHAR(l_resp)  ;
    else
    RETURN TO_CHAR('0')  ;
    END IF;
  EXCEPTION WHEN OTHERS
THEN
APEX_DEBUG.LOG_MESSAGE(
    p_message => 'K2_PKG_CONFIGURATIONS.TERMINATE_INSTANCE_BY_ORIGINATOR Invaled Json Body', 
    p_level => 1 );
 Return '1' ;  

END TERMINATE_INSTANCE_BY_ORIGINATOR;


 FUNCTION TASK_REDIRECT  (   P_FROM_USER  IN VARCHAR2   ,
                            P_TO_USER  IN VARCHAR2,
                            P_SERAIL_NUMBER IN VARCHAR2 ,
                            P_COMMENT    IN VARCHAR2 )
RETURN VARCHAR2 
     IS

  l_rest_url VARCHAR2(1000) ;
  l_resp     CLOB;
  l_BODY CLOB;
  l_obj JSON_OBJECT_T;
  begin
 

l_BODY := JSON_OBJECT (  'fromUserName' value P_FROM_USER,
                         'toUserName' value P_TO_USER,
                         'serialNumber' value P_SERAIL_NUMBER ,
                         'comment' value P_COMMENT  );
  l_obj := JSON_OBJECT_T.parse(l_BODY);
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
  l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK || '/Workflow/Redirect' ;
    -- clear existing headers while setting new ones.
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );

    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
  p_url => l_rest_url ,
  p_http_method => 'PUT',                             
  p_body => l_BODY);

    IF apex_web_service.g_status_code = '200'
    then 
    RETURN TO_CHAR(l_resp)  ;
    else
    RETURN TO_CHAR(apex_web_service.g_status_code)  ;
    END IF;
  EXCEPTION WHEN OTHERS
THEN
APEX_DEBUG.LOG_MESSAGE(
    p_message => 'K2_PKG_CONFIGURATIONS.TASK_REDIRECT Invaled Json Body', 
    p_level => 1 );
 Return '1' ;  

END TASK_REDIRECT;
 

  -- Quote a string literal safely
  FUNCTION ql(p_txt VARCHAR2) RETURN VARCHAR2 IS
  BEGIN
    RETURN '''' || REPLACE(p_txt, '''', '''''') || '''';
  END;

  -- Build normalized events list and suffix for the trigger name
  PROCEDURE build_events(
    p_dml         IN  VARCHAR2,
    o_events_sql  OUT VARCHAR2,   -- e.g. 'INSERT OR UPDATE OR DELETE'
    o_suffix      OUT VARCHAR2    -- e.g. 'IUD' / 'IU' / 'U' ...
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
    IF u IS NOT NULL THEN o_events_sql := NVL(o_events_sql,'') || CASE WHEN o_events_sql IS NULL THEN 'UPDATE' ELSE ' OR UPDATE' END; END IF;
    IF d IS NOT NULL THEN o_events_sql := NVL(o_events_sql,'') || CASE WHEN o_events_sql IS NULL THEN 'DELETE' ELSE ' OR DELETE' END; END IF;
  END;
 
  PROCEDURE create_Procedure_trigger(
     p_schema             IN VARCHAR2,
     p_table_name         IN VARCHAR2,
     p_ProcedureID IN NUMBER,
     p_dml                IN VARCHAR2 DEFAULT 'I',
     p_prefix             IN VARCHAR2 DEFAULT 'WORKFLOW',
     p_timing             IN VARCHAR2 DEFAULT 'BEFORE'
  )   IS
    l_schema_q    VARCHAR2(261);
    l_table_q     VARCHAR2(261);
    l_trg_name    VARCHAR2(128);
    l_trg_name_q  VARCHAR2(261);
    l_events_sql  VARCHAR2(100);
    l_suffix      VARCHAR2(10);
    l_timing      VARCHAR2(10) := UPPER(TRIM(p_timing));
    l_sql         CLOB;
  BEGIN
    -- Validate identifiers and quote them
    l_schema_q := DBMS_ASSERT.ENQUOTE_NAME(DBMS_ASSERT.SIMPLE_SQL_NAME(p_schema), FALSE);
    l_table_q  := DBMS_ASSERT.ENQUOTE_NAME(DBMS_ASSERT.SIMPLE_SQL_NAME(p_table_name), FALSE);

    -- Events
    build_events(p_dml, l_events_sql, l_suffix);

    -- Trigger name: <table>_<prefix>_<suffix>, trimmed to 30 chars
    l_trg_name := SUBSTR(UPPER(p_table_name || '_' || p_prefix || '_' || l_suffix), 1, 30);
    l_trg_name_q := DBMS_ASSERT.ENQUOTE_NAME(DBMS_ASSERT.SIMPLE_SQL_NAME(l_trg_name), FALSE);

    IF l_timing NOT IN ('BEFORE','AFTER') THEN
      RAISE_APPLICATION_ERROR(-20002, 'p_timing must be BEFORE or AFTER');
    END IF;
     
    -- Replace \\ or \\\\ ... with \
      

    -- Compose DDL (use JSON_OBJECT to handle escaping like backslashes safely)
    l_sql :=
      'CREATE OR REPLACE TRIGGER '|| l_schema_q || '.' || l_trg_name_q || CHR(10) ||
      l_timing || ' ' || l_events_sql || ' ON ' || l_schema_q || '.' || l_table_q || CHR(10) ||
      'FOR EACH ROW' || CHR(10) ||
      'DECLARE' || CHR(10) ||
      '  v_app_user VARCHAR2(100);' || CHR(10) ||
      '  v_payload  CLOB;' || CHR(10) ||
      'BEGIN' || CHR(10) ||
      '  v_app_user := NVL(SYS_CONTEXT(''APEX$SESSION'',''APP_USER''),' ||
      '                    SYS_CONTEXT(''USERENV'',''SESSION_USER''));' || CHR(10) ||
      '  v_payload := JSON_OBJECT(' || CHR(10) ||
      '      ''userName''          VALUE v_app_user,' || CHR(10) ||
      '      ''procedureId''  VALUE ' || ql(p_ProcedureID)   || CHR(10)   ||
      '  );' || CHR(10) ||
    '   :NEW.'||p_dml||'_WF_INSTANCE_ID := MOPA_APEX.K2_PKG_CONFIGURATIONS.START_PROCEDURE_INSTANCE(v_payload);'||CHR(10)||
    'END;';
 
 
    EXECUTE IMMEDIATE l_sql;

   END create_Procedure_trigger;





FUNCTION TASK_SHARE  (      P_FROM_USER  IN VARCHAR2   ,
                            P_TO_USER  IN VARCHAR2,
                            P_SERAIL_NUMBER IN VARCHAR2 ,
                            P_COMMENT    IN VARCHAR2 )
RETURN VARCHAR2 
     IS

  l_rest_url VARCHAR2(1000) ;
  l_resp     CLOB;
  l_BODY CLOB;
  l_obj JSON_OBJECT_T;
  begin
l_BODY := JSON_OBJECT (  'fromUserName' value P_FROM_USER,
                         'ListOfUserNames' value P_TO_USER,
                         'serialNumber' value P_SERAIL_NUMBER ,
                         'comment' value P_COMMENT  );
  l_obj := JSON_OBJECT_T.parse(l_BODY);
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
  l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK || '/Workflow/Share' ;
    -- clear existing headers while setting new ones.
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );

    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
  p_url => l_rest_url ,
  p_http_method => 'PUT',                             
  p_body => l_BODY);

    IF apex_web_service.g_status_code = '200'
    then 
    RETURN TO_CHAR(l_resp)  ;
    else
    RETURN TO_CHAR(apex_web_service.g_status_code)  ;
    END IF;
  EXCEPTION WHEN OTHERS
THEN
APEX_DEBUG.LOG_MESSAGE(
    p_message => 'K2_PKG_CONFIGURATIONS.TASK_SHARE Invaled Json Body', 
    p_level => 1 );
 Return apex_web_service.g_status_code ;  

END TASK_SHARE;


FUNCTION TASK_UNSHARE  ( P_CURRENT_USERNAME  IN VARCHAR2   ,P_REMOVED_USERNAME  IN VARCHAR2,P_SERAIL_NUMBER IN VARCHAR2   )   
RETURN VARCHAR2 
     IS

  l_rest_url VARCHAR2(1000) ;
  l_resp     CLOB;
  l_BODY CLOB;
  l_obj JSON_OBJECT_T;
  begin
  l_BODY :=   '{
  "CurrentUserName": "'||P_CURRENT_USERNAME||'", 
  "ToBeRemovedUserName": ["'||P_REMOVED_USERNAME||'"],
  "serialNumber": "'||P_SERAIL_NUMBER||'"
}';
  l_obj := JSON_OBJECT_T.parse(l_BODY);
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
  l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK || '/Workflow/UnShare' ;
    -- clear existing headers while setting new ones.
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );

    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
  p_url => l_rest_url ,
  p_http_method => 'PUT',                             
  p_body => l_BODY);

    IF apex_web_service.g_status_code = '200'
    then 
    RETURN TO_CHAR(l_resp)  ;
    else
    RETURN TO_CHAR('0')  ;
    END IF;
  EXCEPTION WHEN OTHERS
THEN
APEX_DEBUG.LOG_MESSAGE(
    p_message => 'K2_PKG_CONFIGURATIONS.TASK_SHARE Invaled Json Body', 
    p_level => 1 );
 Return TO_CHAR('1')  ;  

END TASK_UNSHARE;
 
FUNCTION GET_ACTION_HISTORY(  P_INSTANCEID    IN VARCHAR2 )
RETURN PROCEDURE_HISTORY_TAB PIPELINED
IS
  -- LOCAL RECORD FOR THE MAIN JSON_TABLE PROJECTION
  CURSOR C_HISTORY IS

SELECT  *
FROM
  json_table(  K2_PKG_CONFIGURATIONS.GET_ACTION_HISTORY_JSON  (P_INSTANCEID)   ,
             '$[*]'
             COLUMNS (
                 "ProcedureInstanceId" NUMBER PATH '$.ProcedureInstanceId',
                 "Actioner" VARCHAR2(4000) PATH '$.Actioner',
                 "Action" VARCHAR2(4000) PATH '$.Action',
                 "Comment"   VARCHAR2(4000) PATH '$.Comment',
                 "isDelegated" VARCHAR2(1000) PATH '$.isDelegated',
                 "DelegatedTo"   VARCHAR2(1000) PATH '$.DelegatedTo',
                  "Date" TIMESTAMP PATH '$.Date' 
             )
  )   J  ;

BEGIN
  FOR H IN C_HISTORY LOOP
  

    PIPE ROW (
      PROCEDURE_HISTORY_ROW (
        H."ProcedureInstanceId",
        H."Actioner",
        H."Action", 			
        H."Comment",
        H."isDelegated" ,  
        H."DelegatedTo", 
        H."Date"   )
    );

      

  END LOOP;

  RETURN;
END GET_ACTION_HISTORY;





FUNCTION GET_OUTBOX_JSON (P_USER IN VARCHAR2 DEFAULT V('APP_USER')  )
RETURN CLOB 
IS
  l_rest_url VARCHAR2(1000) ;
  l_body      VARCHAR2(1000) ; 
  l_resp     CLOB;
  begin
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
  l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK|| '/Workflow/GetOutboxByUser' ;
  l_body := '{"userName": "'||P_USER||'"}';
    -- clear existing headers while setting new ones.
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );

    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
  p_url => l_rest_url ,
  p_http_method => 'POST',                             
  p_body =>l_body
);

  RETURN   (l_resp)  ;

END GET_OUTBOX_JSON;


FUNCTION GET_OUTBOX (P_USER IN VARCHAR2 DEFAULT V('APP_USER')  )
RETURN OUTBOX_TAB_P PIPELINED
IS
  -- LOCAL RECORD FOR THE MAIN JSON_TABLE PROJECTION
  CURSOR C_OUTBOX IS

SELECT  *
FROM
  json_table(  K2_PKG_CONFIGURATIONS.GET_OUTBOX_JSON (P_USER )   ,
             '$[*]'
             COLUMNS (
                    ProcedureInstanceId NUMBER PATH '$.ProcedureInstanceId',
                    Folio VARCHAR2(4000) PATH '$.Folio',
                    ProcedureId NUMBER PATH '$.ProcedureId',
                    ProcedureNameAr VARCHAR2(4000) PATH '$.ProcedureNameAr',
                    ProcedureNameEn VARCHAR2(4000) PATH '$.ProcedureNameEn',
                    Originator VARCHAR2(4000) PATH '$.Originator',
                    Status VARCHAR2(4000) PATH '$.Status',
                    StartDate DATE PATH '$.StartDate',
                    EndDate DATE PATH '$.EndDate')

  )   J  ;

BEGIN
  FOR H IN C_OUTBOX LOOP
  

    PIPE ROW (
      OUTBOX_ROW (
        H.ProcedureInstanceId,
        H.Folio,
        H.ProcedureId,
        H.ProcedureNameAr,
        H.ProcedureNameEn, 			
        H.Originator,
        H.Status ,
        H.StartDate ,
        H.EndDate 
         )
    );

      

  END LOOP;

  RETURN;
END GET_OUTBOX;

FUNCTION GET_EXECUTOR (P_INSTANCEID IN VARCHAR2    )
RETURN VARCHAR2 
 IS
  l_rest_url VARCHAR2(1000) ;
  l_body      VARCHAR2(1000) ; 
  l_resp     CLOB;
  l_Assignee      VARCHAR2(1000) ; 
  PRAGMA UDF;
BEGIN
    apex_web_service.set_request_ecid_context(p_ecid => 'GetAssineesByProcessInstanceId');
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
  l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK|| '/Workflow/GetAssineesByProcessInstanceId' ;
  
  l_body := '{"processInstanceId": "'||P_INSTANCEID||'"}';
    -- clear existing headers while setting new ones.
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );

    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
  p_url => l_rest_url ,
  p_http_method => 'POST',                             
  p_body =>l_body
);
 SELECT JSON_VALUE(l_resp, '$.Assignee') INTO l_Assignee FROM DUAL ;
  RETURN   (l_Assignee)  ;

END GET_EXECUTOR;


FUNCTION GET_ASSINEES_JSON (P_INSTANCEID IN VARCHAR2    )
RETURN CLOB  
 IS
  l_rest_url VARCHAR2(1000) ;
  l_body      VARCHAR2(1000) ; 
  l_resp     CLOB;
  PRAGMA UDF;
BEGIN
    apex_web_service.set_request_ecid_context(p_ecid => 'ProcedureInstanceAllAssignedUsers');
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
  --l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK|| '/Workflow/GetAssineesByProcessInstanceId' ;
      l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK|| '/Workflow/ProcedureInstanceAllAssignedUsers' ;

  l_body := '{"ProcedureInstanceId": "'||P_INSTANCEID||'"}';
    -- clear existing headers while setting new ones.
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );

    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
  p_url => l_rest_url ,
  p_http_method => 'POST',                             
  p_body =>l_body
);

  RETURN   (l_resp)  ;

END GET_ASSINEES_JSON;


FUNCTION GET_ASSINEES (P_INSTANCEID IN VARCHAR2    )
RETURN ASSINEE_TAB PIPELINED
IS
  -- LOCAL RECORD FOR THE MAIN JSON_TABLE PROJECTION
  CURSOR C_ASSINEE IS

SELECT  *
FROM
  json_table(  GET_ASSINEES_JSON (P_INSTANCEID )   ,
             '$[*]'
            -- COLUMNS (  Assinees VARCHAR2(4000) PATH '$.Assignee' )
              COLUMNS (  value VARCHAR2(4000) PATH '$' )

  )   J  ;

BEGIN
  FOR H IN C_ASSINEE LOOP
  

    PIPE ROW (
      ASSINEE_ROW_O (
        P_INSTANCEID,
        H.value  
         )
    );

      

  END LOOP;

  RETURN;
END GET_ASSINEES;

 
FUNCTION SET_USER_IN_OFFICE (p_user_name    IN VARCHAR2 DEFAULT V('APP_USER') )
 RETURN VARCHAR2
     IS
  l_resp     CLOB;
  l_body   CLOB;
 l_rest_url VARCHAR2(1000);
 l_obj JSON_OBJECT_T;
  begin
   apex_web_service.set_request_ecid_context(p_ecid => 'SetUserInOffice');
  K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
  l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK|| '/User/SetUserInOffice' ;

    -- set Body
l_body := JSON_OBJECT ('userName' value p_user_name );
  l_obj := JSON_OBJECT_T.parse(l_body);

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );
    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
          p_url => l_rest_url  ,
          p_http_method => 'PUT',                             
          p_body => l_body);
    IF apex_web_service.g_status_code = '200'
    then 
    return l_resp;
    else
    RETURN '1';
    END IF;

EXCEPTION WHEN OTHERS
THEN
APEX_DEBUG.LOG_MESSAGE(
    p_message => 'K2_PKG_CONFIGURATIONS.SET_USER_IN_OFFICE Invaled Json Body', 
    p_level => 1 );
     RETURN '0';

END SET_USER_IN_OFFICE ;

FUNCTION SET_USER_OUT_OFFICE (P_USERNAME   IN VARCHAR2 DEFAULT V('APP_USER'),
                             P_GENERAL_DELEGATE  IN VARCHAR2,
                             P_DELEGATELIST  IN VARCHAR2,
                             P_START_DATE  IN DATE,
                             P_END_DATE  IN DATE)
 RETURN VARCHAR2                            
     IS
  l_resp     CLOB;
  l_body   CLOB;
 l_rest_url VARCHAR2(1000);
 l_obj JSON_OBJECT_T;
  begin
     apex_web_service.set_request_ecid_context(p_ecid => 'SetUserOutOfOffice');
  K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
  l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK|| '/User/SetUserOutOfOffice' ;
 
    -- set Body
l_body := JSON_OBJECT   ('userName' value P_USERNAME ,
                         'GeneralDelegate' value P_GENERAL_DELEGATE ,
                         'delegateList' value P_DELEGATELIST ,
                         'startDate' value P_START_DATE ,
                         'endDate' value P_END_DATE   );
  l_obj := JSON_OBJECT_T.parse(l_body);

    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );
    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
          p_url => l_rest_url  ,
          p_http_method => 'PUT',                             
          p_body => l_body);
    IF apex_web_service.g_status_code = '200'
    then 
    return l_resp;
    else
    RETURN l_body;
    END IF;

EXCEPTION WHEN OTHERS
THEN
APEX_DEBUG.LOG_MESSAGE(
    p_message => 'K2_PKG_CONFIGURATIONS.SET_USER_IN_OFFICE Invaled Json Body', 
    p_level => 1 );
     RETURN '0';

END SET_USER_OUT_OFFICE ;


PROCEDURE DynamicUpdate(
    p_table_name IN VARCHAR2,
    p_columns IN VARCHAR2,
    p_values IN VARCHAR2,
    p_conditions IN VARCHAR2)
AS
    sql_query VARCHAR2(1000);
    v_columns dbms_sql.varchar2_table;
    v_values dbms_sql.varchar2_table;
    l_count INTEGER;
BEGIN
    -- Splitting columns and values into arrays
    SELECT regexp_substr(p_columns, '[^,]+', 1, level) BULK COLLECT INTO v_columns
    FROM dual
    CONNECT BY regexp_substr(p_columns, '[^,]+', 1, level) IS NOT NULL;

    SELECT regexp_substr(p_values, '[^,]+', 1, level) BULK COLLECT INTO v_values
    FROM dual
    CONNECT BY regexp_substr(p_values, '[^,]+', 1, level) IS NOT NULL;

    -- Ensure both arrays have the same length
    IF v_columns.COUNT != v_values.COUNT THEN
        RAISE_APPLICATION_ERROR(-20001, 'Mismatched columns and values count.');
    END IF;

    -- Constructing SQL query
    sql_query := 'UPDATE ' || p_table_name || ' SET ';

    FOR i IN 1..v_columns.COUNT LOOP
        sql_query := sql_query || v_columns(i) || ' = ''' || REPLACE(v_values(i), '''', '''''') || '''';
        IF i < v_columns.COUNT THEN
            sql_query := sql_query || ', ';
        END IF;
    END LOOP;

    sql_query := sql_query || ' WHERE ' || p_conditions;

    -- Executing dynamic SQL
    EXECUTE IMMEDIATE sql_query;

    -- Optional: Output the executed SQL for debugging
    -- DBMS_OUTPUT.PUT_LINE(sql_query);
EXCEPTION
    WHEN OTHERS THEN
        -- Error handling
        DBMS_OUTPUT.PUT_LINE('An error occurred: ' || SQLERRM);
        -- Re-raise the exception
        RAISE;
END DynamicUpdate;

FUNCTION GET_ACTION_TABLES (P_USERNAME   IN VARCHAR2  ,P_SERAIL_NUMBER IN VARCHAR2) 
RETURN SYS.ODCIVARCHAR2LIST   PIPELINED
  IS

    CURSOR C_ACTIONS IS 
    SELECT Action
FROM   
       JSON_TABLE(K2_PKG_CONFIGURATIONS.GET_INBOX_BY_USER(P_USERNAME), '$[*]'
         COLUMNS ( 
           TaskSerialNumber  VARCHAR2(50)  PATH '$.TaskSerialNumber',
           NESTED PATH '$.Actions[*]'
             COLUMNS (
               Action  VARCHAR2(100) PATH '$.Action' 
             )
         )
       ) WHERE TaskSerialNumber LIKE P_SERAIL_NUMBER ;

   BEGIN
    FOR AC IN C_ACTIONS
    LOOP
      PIPE ROW ( AC.Action  );
    END LOOP;

    RETURN;
  END GET_ACTION_TABLES;

FUNCTION GET_ASSINEES_USERS(P_INSTANCEID IN VARCHAR2)
RETURN VARCHAR2 
IS
  V_ASSINEES_USERS VARCHAR2(4000);
BEGIN
  SELECT LISTAGG(a.value, ',') WITHIN GROUP (ORDER BY a.value)
  INTO V_ASSINEES_USERS
  FROM (
    SELECT DISTINCT value
    FROM JSON_TABLE(K2_PKG_CONFIGURATIONS.GET_ASSINEES_JSON(P_INSTANCEID), '$[*]'
         --COLUMNS assignee VARCHAR2(200) PATH '$.Assignee')
         COLUMNS value VARCHAR2(200) PATH '$')

  ) a;
    
 -- INNER JOIN AMSADMIN.USERS U  ON UPPER(U.WINDOWS_USER_NAME) = UPPER(a.value);
  RETURN NVL(V_ASSINEES_USERS, '');
EXCEPTION
  WHEN NO_DATA_FOUND THEN
    RETURN '';
  WHEN OTHERS THEN
    RETURN '';
END GET_ASSINEES_USERS;

FUNCTION GET_ASSINEES_NAMES(P_INSTANCEID IN VARCHAR2)
RETURN VARCHAR2 
IS
  V_ASSINEES_NAMES VARCHAR2(4000);
BEGIN
  SELECT LISTAGG(U.FULL_USER_NAME_A, ',') WITHIN GROUP (ORDER BY U.FULL_USER_NAME_A)
  INTO V_ASSINEES_NAMES
  FROM (
    SELECT DISTINCT assignee
    FROM JSON_TABLE(K2_PKG_CONFIGURATIONS.GET_ASSINEES_JSON(P_INSTANCEID), '$[*]'
         COLUMNS assignee VARCHAR2(200) PATH '$.Assignee')
         
  ) a
  INNER JOIN AMSADMIN.USERS U 
    ON UPPER(U.WINDOWS_USER_NAME) = UPPER(a.assignee);
    
  RETURN NVL(V_ASSINEES_NAMES, '');
EXCEPTION
  WHEN NO_DATA_FOUND THEN
    RETURN '';
  WHEN OTHERS THEN
    RETURN '';
END GET_ASSINEES_NAMES;


FUNCTION GET_ACTION_HISTORY_FULL(  P_INSTANCEID    IN VARCHAR2 )
RETURN HISTORY_TAB PIPELINED
IS
  -- LOCAL RECORD FOR THE MAIN JSON_TABLE PROJECTION
  CURSOR C_HISTORY IS

SELECT   "ProcessInstanceID" ,
                 "Folio" ,
                  DECODE ("Description" , 'event task finished' ,K2_PKG_CONFIGURATIONS.GET_EXECUTOR(P_INSTANCEID) ,"UserName" )"UserName" ,
                 "ActivityDisplayName"  ,
                   DECODE ("Description" , 'event task finished' ,'إنهاء' ,"Action" ) "Action" ,
                 "StartDate"   ,
                  "To" ,
                 "Description" 
FROM
  json_table(  K2_PKG_CONFIGURATIONS.GET_ACTION_HISTORY_JSON  (P_INSTANCEID)   ,
             '$[*]'
             COLUMNS (
                 "ProcessInstanceID" VARCHAR2(4000) PATH '$.ProcessInstanceID',
                 "Folio" VARCHAR2(4000) PATH '$.Folio',
                 "UserName" VARCHAR2(4000) PATH '$.UserName',
                 "ActivityDisplayName"   VARCHAR2(4000) PATH '$.ActivityDisplayName',
                 "Action" VARCHAR2(1000) PATH '$.Action',
                 "StartDate"  TIMESTAMP PATH '$.StartDate',
                  "To" VARCHAR2(4000) PATH '$.To',
                 "Description" VARCHAR2(4000) PATH '$.Description'
             )
  )   J WHERE  J."ActivityDisplayName" NOT IN ('Set Variables' )    ;

BEGIN
  FOR H IN C_HISTORY LOOP
  

    PIPE ROW (
      HISTORY_ROW_O (
        H."ProcessInstanceID",
        H."Folio",
        H."UserName", 			
        H."ActivityDisplayName",
        H."Action" ,  
        H."StartDate", 
        H."To" ,
        H."Description" )
    );

      

  END LOOP;

  RETURN;
END GET_ACTION_HISTORY_FULL;

 PROCEDURE   GRANT_TABLE_ACCESS(
    p_schema_name IN VARCHAR2, 
    p_table_name IN VARCHAR2,
    p_grantee IN VARCHAR2,
    p_privilege IN VARCHAR2 DEFAULT 'UPDATE'
)

IS
    l_sql VARCHAR2(500);
BEGIN
    -- Validate inputs to prevent SQL injection
    IF REGEXP_LIKE(p_table_name, '^[A-Za-z0-9_]+$') 
       AND REGEXP_LIKE(p_grantee, '^[A-Za-z0-9_]+$') THEN
        
        l_sql := 'GRANT ' || p_privilege || ' ON '||p_schema_name||'.' || p_table_name || 
                 ' TO ' || p_grantee;
        
        EXECUTE IMMEDIATE l_sql;
    ELSE
        RAISE_APPLICATION_ERROR(-20001, 'Invalid table or schema name');
    END IF;
END GRANT_TABLE_ACCESS;

FUNCTION GET_APP_OUTBOX (P_USER IN VARCHAR2 DEFAULT V('APP_USER') ,P_APP IN VARCHAR2 DEFAULT V('APP_ID')   )
RETURN OUTBOX_APP_TAB PIPELINED
IS
  -- LOCAL RECORD FOR THE MAIN JSON_TABLE PROJECTION
  CURSOR C_OUTBOX IS

SELECT  WorkflowName	,INSTANCEID,	Folio	,StartDate,	FinishDate	,Status,	Assignees ,CON.APPLICATION_ID
FROM
  json_table(  K2_PKG_CONFIGURATIONS.GET_OUTBOX_JSON (P_USER )   ,
             '$[*]'
             COLUMNS (
                 WorkflowName VARCHAR2(4000) PATH '$.WorkflowName',
                 InstanceID VARCHAR2(4000) PATH '$.ProcessInstanceID',
                 Folio VARCHAR2(4000) PATH '$.Folio',
                 StartDate  DATE PATH '$.StartDate',
                 FinishDate  DATE PATH '$.FinishDate',
                 Status VARCHAR2(4000) PATH '$.Status' ,
                 Assignees VARCHAR2(4000) PATH '$.Assignees'
             )
  )   J ,DEPRECATED_K2_CONFIGURATIONS CON ,
  TABLE(get_col_pipe(CON.SCHEMA,CON.TABLE_NAME,CON.DML||'_WF_INSTANCE_ID','=', 'WF_INSTANCE_ID',J.INSTANCEID ,CON.DML)) S
  WHERE REPLACE(j.WorkflowName,'\','\\') = CON.WORKFLOW_NAME 
  AND S.COLUMN_VALUE = InstanceID
  AND CON.APPLICATION_ID = P_APP ;

BEGIN
  FOR H IN C_OUTBOX LOOP
  

    PIPE ROW (
      OUTBOX_APP_ROW (
        H.APPLICATION_ID,
        H.WorkflowName,
        H.InstanceID,
        H.Folio, 			
        H.StartDate,
        H.FinishDate ,
        H.Status ,
        H.Assignees 
         )
    );

      

  END LOOP;

  RETURN;
END GET_APP_OUTBOX;

FUNCTION VIEW_PARTICIPATE_JSON (P_USER IN VARCHAR2 DEFAULT V('APP_USER')  )
RETURN CLOB 
IS
  l_rest_url VARCHAR2(1000) ;
  l_body      VARCHAR2(1000) ; 
  l_resp     CLOB;
  begin
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
  l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK|| '/Workflow/UserViewParticipate' ;
  l_body := '{"userName": "'||P_USER||'"}';
    -- clear existing headers while setting new ones.
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );

    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
  p_url => l_rest_url ,
  p_http_method => 'POST',                             
  p_body =>l_body
);

  RETURN   (l_resp)  ;

END VIEW_PARTICIPATE_JSON;


FUNCTION VIEW_PARTICIPATE (P_USER IN VARCHAR2 DEFAULT V('APP_USER')  )
RETURN PARTICIPATE_TAB PIPELINED
IS
  -- LOCAL RECORD FOR THE MAIN JSON_TABLE PROJECTION
  CURSOR C_PARTICIPATE IS

SELECT  *
FROM
  json_table(  K2_PKG_CONFIGURATIONS.VIEW_PARTICIPATE_JSON (P_USER )   ,
             '$[*]'
             COLUMNS (
                    ProcedureInstanceId NUMBER PATH '$.ProcedureInstanceId',
                    Folio VARCHAR2(4000) PATH '$.Folio',
                    ProcedureId NUMBER PATH '$.ProcedureId',
                    ProcedureNameAr VARCHAR2(4000) PATH '$.ProcedureNameAr',
                    ProcedureNameEn VARCHAR2(4000) PATH '$.ProcedureNameEn',
                    Originator VARCHAR2(4000) PATH '$.Originator',
                    Status VARCHAR2(4000) PATH '$.Status',
                    StartDate DATE PATH '$.StartDate',
                    EndDate DATE PATH '$.EndDate')

  )   J  ;

BEGIN
  FOR H IN C_PARTICIPATE LOOP
  

    PIPE ROW (
      PARTICIPATE_ROW (
        H.ProcedureInstanceId,
        H.Folio,
        H.ProcedureId,
        H.ProcedureNameAr,
        H.ProcedureNameEn, 			
        H.Originator,
        H.Status ,
        H.StartDate ,
        H.EndDate 
         )
    );

      

  END LOOP;

  RETURN;
END VIEW_PARTICIPATE;



FUNCTION GET_FULL_OUTBOX (P_USER IN VARCHAR2 DEFAULT V('APP_USER') ,P_APP IN VARCHAR2 DEFAULT V('APP_ID')   )
RETURN FULL_OUTBOX_TAB PIPELINED  
IS
  -- LOCAL RECORD FOR THE MAIN JSON_TABLE PROJECTION
  CURSOR C_OUTBOX IS

SELECT  J.*
FROM
  json_table(  K2_PKG_CONFIGURATIONS.GET_OUTBOX_JSON (P_USER )   ,
             '$[*]'
             COLUMNS (
                    ProcedureInstanceId NUMBER PATH '$.ProcedureInstanceId',
                    Folio VARCHAR2(4000) PATH '$.Folio',
                    ProcedureId NUMBER PATH '$.ProcedureId',
                    ProcedureNameAr VARCHAR2(4000) PATH '$.ProcedureNameAr',
                    ProcedureNameEn VARCHAR2(4000) PATH '$.ProcedureNameEn',
                    Originator VARCHAR2(4000) PATH '$.Originator',
                    Status VARCHAR2(4000) PATH '$.Status',
                    StartDate DATE PATH '$.StartDate',
                    EndDate DATE PATH '$.EndDate')

  )   J ,K2_PROCEDURE_CONFIGURATIONS CON ,
  TABLE(get_col_pipe(CON.SCHEMA,CON.TABLE_NAME,CON.DML||'_WF_INSTANCE_ID','=', 'WF_INSTANCE_ID',J.ProcedureInstanceId ,CON.DML)) S
  WHERE  j.ProcedureId = CON.PROCEDUREID 
  AND S.COLUMN_VALUE = j.ProcedureInstanceId
  AND CON.APPLICATION_ID = P_APP ;

BEGIN
  FOR H IN C_OUTBOX LOOP
  

    PIPE ROW (
      FULL_OUTBOX_ROW (
        P_APP,
        H.ProcedureInstanceId,
        H.Folio,
        H.ProcedureId,
        H.ProcedureNameAr,
        H.ProcedureNameEn, 			
        H.Originator,
        H.Status ,
        H.StartDate ,
        H.EndDate 
         )
    );

      

  END LOOP;

  RETURN;
END GET_FULL_OUTBOX;

 
 
FUNCTION GET_ORIGINATOR ( P_INSTANCEID    IN VARCHAR2  ) 
RETURN VARCHAR2
IS
V_ORIGINATOR  VARCHAR2(1000);
BEGIN
SELECT ACTIONER INTO V_ORIGINATOR FROM TABLE (K2_PKG_CONFIGURATIONS.GET_ACTION_HISTORY(P_INSTANCEID))   WHERE ACTION_TAKEN = 'Start' ;
RETURN V_ORIGINATOR ;
EXCEPTION
  WHEN NO_DATA_FOUND THEN
    RETURN '';
  WHEN OTHERS THEN
    RETURN '';
 END GET_ORIGINATOR ;


FUNCTION GET_ARCHIVE_INBOX  (P_USER IN VARCHAR2 DEFAULT V('APP_USER') ,P_APP IN VARCHAR2 DEFAULT V('APP_ID')   )
RETURN ARCHIVE_TAB PIPELINED
  IS
    p_schema_name  VARCHAR2(200) ;  
    p_table_name  VARCHAR2(200) ;  
    p_column_name  VARCHAR2(200) ;  
    p_dml  CHAR(1) ;  

  BEGIN
    -------------------------------------------------------------------
    -- 1) Get dynamic table name from Configurations table
    -------------------------------------------------------------------
    SELECT SCHEMA, table_name,DML INTO p_schema_name ,p_table_name ,p_dml
    FROM K2_PROCEDURE_CONFIGURATIONS 
    WHERE PROCEDUREID = 1;

    FOR r_inst IN (
    -- LEVEL 1: GET ALL INSTANCE IDS
    SELECT S.COLUMN_VALUE AS INSTANCE_ID
    FROM TABLE(
            get_col_pipe(p_schema_name ,p_table_name,
                p_dml || '_WF_INSTANCE_ID',
                'IS NOT NULL',
                'WF_INSTANCE_ID',
                NULL,
                p_dml
            )
        ) S
)
LOOP
    -- LEVEL 2: DEPENDENT QUERY USING INSTANCE_ID
    FOR R IN (
        SELECT 
            OUTBOX.APPLICATION_ID,
            I.COLUMN_VALUE AS INSTANCEID,
            OUTBOX.FOLIO,
            OUTBOX.PROCEDUREID,
            OUTBOX.PROCEDURENAMEAR,
            OUTBOX.PROCEDURENAMEEN,
            S.COLUMN_VALUE AS SUBJECT_VALUE,
            OUTBOX.ORIGINATOR,
            P.ASSINEE AS PARTICIPATOR,
            H.ACTIONER,
            H.ACTION_TAKEN,
            H.ACTION_DATE
        FROM K2_PROCEDURE_CONFIGURATIONS CON,
             -- TABLE NAME IS DYNAMIC
             TABLE(
               get_col_pipe(
                   CON.SCHEMA,
                   CON.TABLE_NAME,
                   CON.DML || '_WF_INSTANCE_ID',
                   '=',
                   'WF_INSTANCE_ID',
                   r_inst.INSTANCE_ID,     -- <-- FROM FIRST LEVEL
                   CON.DML
               )
             ) I,
             TABLE (
               K2_PKG_CONFIGURATIONS.GET_FULL_OUTBOX(
                   K2_PKG_CONFIGURATIONS.GET_ORIGINATOR( r_inst.INSTANCE_ID),
                   p_app
               )
             ) OUTBOX,
             TABLE (K2_PKG_CONFIGURATIONS.GET_ASSINEES( r_inst.INSTANCE_ID)) P,
             TABLE (K2_PKG_CONFIGURATIONS.GET_ACTION_HISTORY( r_inst.INSTANCE_ID)) H,
             TABLE (
                 get_col_pipe(
                     CON.SCHEMA,
                     CON.TABLE_NAME,
                     CON.SUBJECT_COLUMN,
                     '=',
                     'WF_INSTANCE_ID',
                     OUTBOX.ProcedureInstanceID,
                     CON.DML
                 )
             ) S
        WHERE  
            H.ACTION_TAKEN = 'Complete'
        AND OUTBOX.PROCEDUREID = CON.PROCEDUREID
        AND OUTBOX.PROCEDUREINSTANCEID = r_inst.INSTANCE_ID
        AND P.ASSINEE = p_user
    )
    LOOP
      
        PIPE ROW (
            ARCHIVE_ROW(
                R.APPLICATION_ID,
                R.INSTANCEID,
                R.FOLIO,
                R.PROCEDUREID,
                R.PROCEDURENAMEAR,
                R.PROCEDURENAMEEN,
                R.SUBJECT_VALUE,
                R.ORIGINATOR,  
                R.PARTICIPATOR, 
                R.ACTIONER,
                R.ACTION_TAKEN,
                R.ACTION_DATE
            )
        );
    END LOOP;    
 END LOOP;  
    RETURN;
  END GET_ARCHIVE_INBOX;

   FUNCTION GET_USER_VIEW_JSON  (P_USER IN VARCHAR2 DEFAULT V('APP_USER')    ) 
   RETURN CLOB
     IS
  l_rest_url VARCHAR2(1000) ;
  l_resp     CLOB;
  begin
 K2_PKG_CONFIGURATIONS.G_WF_LINK  := GET_WF_SERVER ('K2_API' );
   l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK|| '/Workflow/UserView' ;
    -- clear existing headers while setting new ones.
    apex_web_service.set_request_headers(
        p_name_01        => 'Content-Type',
        p_value_01       => 'application/json',
        p_reset          => true,
        p_skip_if_exists => true );

    -- Call the REST API. 
  l_resp := apex_web_service.make_rest_request(
  p_url => l_rest_url ,
  p_http_method => 'POST',                             
  p_body =>  (' {"userName": "'||p_user||'"}')  );

  RETURN   (l_resp)  ;
 END GET_USER_VIEW_JSON;


 FUNCTION GET_USER_VIEWS(
    P_USER    IN VARCHAR2 DEFAULT V('APP_USER') ,P_APP IN VARCHAR2 DEFAULT V('APP_ID') 
  ) RETURN VIEWS_TAB PIPELINED
  IS
    -- LOCAL RECORD FOR THE MAIN JSON_TABLE PROJECTION
    CURSOR C_INBOX IS
      SELECT J.* ,S.COLUMN_VALUE AS SUBJECT,CON.APPLICATION_ID
      FROM JSON_TABLE(
             K2_PKG_CONFIGURATIONS.GET_USER_VIEW_JSON(P_USER),
             '$[*]'
             COLUMNS (
              ProcedureId        NUMBER  PATH '$.ProcedureId',
               ProcedureNameAr    VARCHAR2(1000)  PATH '$.ProcedureNameAr',
               ProcedureNameEn    VARCHAR2(1000)  PATH '$.ProcedureNameEn',
               ProcedureInstanceId NUMBER  PATH '$.ProcedureInstanceId',
               STATUS              VARCHAR2(1000)  PATH '$.Status',
               FOLIO               VARCHAR2(1000)  PATH '$.Folio',
               Originator           VARCHAR2(1000)  PATH '$.Originator',
               StartDate      DATE   PATH '$.StartDate',
               EndDate       DATE   PATH '$.EndDate' 
             )
           ) J ,K2_PROCEDURE_CONFIGURATIONS CON ,
             TABLE(get_col_pipe(CON.SCHEMA,CON.TABLE_NAME,CON.SUBJECT_COLUMN,'=', 'WF_INSTANCE_ID',J.ProcedureInstanceID ,CON.DML)) S
WHERE  J.ProcedureId   = CON.ProcedureId
AND CON.APPLICATION_ID = P_APP;
 
  BEGIN
    FOR R IN C_INBOX LOOP

      PIPE ROW (
         VIEWS_ROW(
               TO_NUMBER(R.APPLICATION_ID),
               R.ProcedureInstanceID ,
               R.FOLIO   ,
               R.ProcedureId     ,
               R.ProcedureNameAr    ,
               R.ProcedureNameEn    ,
               R.SUBJECT,
               R.Originator  ,
               R.STATUS   ,
               R.StartDate   ,
               R.EndDate       
        )
      );
    END LOOP;

    RETURN;
  END GET_USER_VIEWS;
  FUNCTION get_procedure_history (
    P_INSTANCEID        IN VARCHAR2,
    p_hide_redirected   CHAR DEFAULT 'Y'
)
RETURN t_action_tab PIPELINED
AS
    l_redirect_users        SYS.ODCIVARCHAR2LIST := SYS.ODCIVARCHAR2LIST();
    l_seen_persons          SYS.ODCIVARCHAR2LIST := SYS.ODCIVARCHAR2LIST();
    v_json                  CLOB := K2_PKG_CONFIGURATIONS.GET_ACTION_HISTORY_JSON(P_INSTANCEID);
    v_last_redirect_ts      TIMESTAMP;
    v_last_redirect_to      VARCHAR2(200);
    v_unique_mode           BOOLEAN := (p_hide_redirected = 'Y'); -- ? نفس الباراميتر يتحكم في منع التكرار

    ---------------------------------------------------------------------
    -- Parse timestamp safely
    ---------------------------------------------------------------------
    FUNCTION parse_ts(p_str VARCHAR2) RETURN TIMESTAMP IS
        v_ts TIMESTAMP;
    BEGIN
        BEGIN
            v_ts := TO_TIMESTAMP(p_str, 'YYYY-MM-DD"T"HH24:MI:SS.FF');
        EXCEPTION
            WHEN OTHERS THEN
                v_ts := TO_TIMESTAMP(p_str, 'YYYY-MM-DD"T"HH24:MI:SS');
        END;
        RETURN v_ts;
    END;

    ---------------------------------------------------------------------
    -- Exists in redirect list?
    ---------------------------------------------------------------------
    FUNCTION is_redirected_user(p_name VARCHAR2) RETURN BOOLEAN IS
    BEGIN
        IF p_name IS NULL THEN
            RETURN FALSE;
        END IF;

        FOR i IN 1 .. l_redirect_users.COUNT LOOP
            IF l_redirect_users(i) = p_name THEN
                RETURN TRUE;
            END IF;
        END LOOP;

        RETURN FALSE;
    END;

    ---------------------------------------------------------------------
    -- Hide person? (only when p_hide_redirected = 'Y')
    -- with exception: allow final receiver (last redirect_to) to appear
    ---------------------------------------------------------------------
    FUNCTION hide_person(p_name VARCHAR2) RETURN BOOLEAN IS
    BEGIN
        IF p_hide_redirected <> 'Y' THEN
            RETURN FALSE;
        END IF;

        IF p_name IS NULL THEN
            RETURN FALSE;
        END IF;

        IF is_redirected_user(p_name)
           AND (v_last_redirect_to IS NULL OR p_name <> v_last_redirect_to) THEN
            RETURN TRUE;
        END IF;

        RETURN FALSE;
    END;

    ---------------------------------------------------------------------
    -- Seen person? (used only in unique mode)
    ---------------------------------------------------------------------
    FUNCTION is_seen(p_name VARCHAR2) RETURN BOOLEAN IS
    BEGIN
        IF p_name IS NULL THEN
            RETURN TRUE;
        END IF;

        FOR i IN 1 .. l_seen_persons.COUNT LOOP
            IF l_seen_persons(i) = p_name THEN
                RETURN TRUE;
            END IF;
        END LOOP;

        RETURN FALSE;
    END;

    PROCEDURE mark_seen(p_name VARCHAR2) IS
    BEGIN
        IF p_name IS NOT NULL THEN
            l_seen_persons.EXTEND;
            l_seen_persons(l_seen_persons.COUNT) := p_name;
        END IF;
    END;

BEGIN
    ---------------------------------------------------------------------
    -- Pass 1: Build redirect users list + last redirect_to
    ---------------------------------------------------------------------
    v_last_redirect_ts := NULL;
    v_last_redirect_to := NULL;

    FOR r IN (
        SELECT
            actioner,
            delegated_to,
            action_date_raw
        FROM JSON_TABLE(
            v_json,
            '$[*]'
            COLUMNS (
                actioner        VARCHAR2(100) PATH '$.Actioner',
                action_type     VARCHAR2(50)  PATH '$.Action',
                delegated_to    VARCHAR2(200) PATH '$.DelegatedTo',
                action_date_raw VARCHAR2(50)  PATH '$.Date'
            )
        )
        WHERE action_type = 'Redirect'
    )
    LOOP
        l_redirect_users.EXTEND;
        l_redirect_users(l_redirect_users.COUNT) := r.actioner;

        DECLARE
            v_ts TIMESTAMP;
        BEGIN
            v_ts := parse_ts(r.action_date_raw);
            IF v_last_redirect_ts IS NULL OR v_ts > v_last_redirect_ts THEN
                v_last_redirect_ts := v_ts;
                v_last_redirect_to := r.delegated_to;
            END IF;
        END;
    END LOOP;


    ---------------------------------------------------------------------
    -- Pass 2: Process all JSON rows
    ---------------------------------------------------------------------
    FOR r IN (
        SELECT *
        FROM JSON_TABLE(
            v_json,
            '$[*]'
            COLUMNS (
                actioner          VARCHAR2(100) PATH '$.Actioner',
                action_type       VARCHAR2(50)  PATH '$.Action',
                comments          VARCHAR2(500) PATH '$.Comment',
                is_delegated      VARCHAR2(5)   PATH '$.isDelegated',
                delegated_to      VARCHAR2(200) PATH '$.DelegatedTo',
                action_date_raw   VARCHAR2(50)  PATH '$.Date'
            )
        )
    )
    LOOP

        -----------------------------------------------------------------
        -- Assigning: split comment list
        -----------------------------------------------------------------
        IF r.action_type = 'Assigning' THEN
            DECLARE
                v_comment VARCHAR2(500) := REGEXP_REPLACE(r.comments, '^Assigning to\s*', '');
                v_person  VARCHAR2(200);
                v_dt      VARCHAR2(30);
            BEGIN
                v_dt := TO_CHAR(parse_ts(r.action_date_raw), 'DD-MM-YYYY HH24:MI');

                FOR i IN 1 .. REGEXP_COUNT(v_comment, ';') + 1 LOOP
                    v_person := TRIM(REGEXP_SUBSTR(v_comment, '[^;]+', 1, i));

                    IF v_person <> r.actioner THEN

                        IF NOT hide_person(v_person)
                           AND (NOT v_unique_mode OR NOT is_seen(v_person)) THEN

                            PIPE ROW (
                                t_action_row(
                                    r.actioner,
                                    r.action_type,
                                    v_person,
                                    v_dt
                                )
                            );

                            IF v_unique_mode THEN
                                mark_seen(v_person);
                            END IF;

                        END IF;

                    END IF;
                END LOOP;
            END;

        -----------------------------------------------------------------
        -- Other actions
        -----------------------------------------------------------------
        ELSE
            DECLARE
                v_person VARCHAR2(200) :=
                    CASE
                        WHEN r.is_delegated = 'true' THEN r.delegated_to
                        ELSE r.actioner
                    END;
                v_dt VARCHAR2(30);
            BEGIN
                v_dt := TO_CHAR(parse_ts(r.action_date_raw), 'DD-MM-YYYY HH24:MI');

                IF NOT hide_person(v_person)
                   AND (NOT v_unique_mode OR NOT is_seen(v_person)) THEN

                    PIPE ROW (
                        t_action_row(
                            r.actioner,
                            r.action_type,
                            v_person,
                            v_dt
                        )
                    );

                    IF v_unique_mode THEN
                        mark_seen(v_person);
                    END IF;

                END IF;

            END;
        END IF;

    END LOOP;

    RETURN;
END get_procedure_history;

 

  -- basic identifier whitelist (avoid SQL injection via schema/table names)
  FUNCTION is_safe_ident(p IN VARCHAR2) RETURN BOOLEAN IS
  BEGIN
    RETURN REGEXP_LIKE(p, '^[A-Z][A-Z0-9_$#]*$', 'i');
  END;

  FUNCTION get_instance_rows_json(
    p_procedureid     IN NUMBER,
    p_instance_id     IN VARCHAR2
  ) RETURN CLOB
  IS
    l_schema          VARCHAR2(128);
    l_table           VARCHAR2(128);
    l_dml             VARCHAR2(10);
    l_instance_col    VARCHAR2(128);

    l_sql             CLOB;
    l_cur             INTEGER;
    l_col_cnt         INTEGER;
    l_desc            DBMS_SQL.DESC_TAB2;

    l_vc              VARCHAR2(32767);
    l_num             NUMBER;
    l_dt              DATE;

    l_out             CLOB;
    l_first_row       BOOLEAN := TRUE;
  BEGIN
    -- 1) read configuration
    SELECT a.schema, a.table_name, a.dml
      INTO l_schema, l_table, l_dml
      FROM k2_procedure_configurations a
     WHERE a.procedureid = p_procedureid;

    IF NOT is_safe_ident(l_schema) OR NOT is_safe_ident(l_table) THEN
      RAISE_APPLICATION_ERROR(-20001, 'Unsafe schema/table name in configuration.');
    END IF;

    -- 2) compute instance column from DML (example: 'I' => I_WF_INSTANCE_ID)
    l_instance_col := UPPER(TRIM(l_dml)) || '_WF_INSTANCE_ID';

    IF NOT is_safe_ident(l_instance_col) THEN
      RAISE_APPLICATION_ERROR(-20002, 'Unsafe instance column name computed from DML.');
    END IF;

    -- 3) dynamic query (all columns)
    l_sql :=
      'SELECT t.* '||
      '  FROM '||DBMS_ASSERT.ENQUOTE_NAME(l_schema, FALSE)||'.'||DBMS_ASSERT.ENQUOTE_NAME(l_table, FALSE)||' t '||
      ' WHERE t.'||DBMS_ASSERT.ENQUOTE_NAME(l_instance_col, FALSE)||' = :b_instance_id';

    -- 4) execute + describe
    l_cur := DBMS_SQL.OPEN_CURSOR;
    DBMS_SQL.PARSE(l_cur, l_sql, DBMS_SQL.NATIVE);

    DBMS_SQL.BIND_VARIABLE(l_cur, ':b_instance_id', p_instance_id);

    DBMS_SQL.DESCRIBE_COLUMNS2(l_cur, l_col_cnt, l_desc);

    -- define columns (handle common types)
    FOR i IN 1 .. l_col_cnt LOOP
      CASE l_desc(i).col_type
        WHEN 2   THEN DBMS_SQL.DEFINE_COLUMN(l_cur, i, l_num);        -- NUMBER
        WHEN 12  THEN DBMS_SQL.DEFINE_COLUMN(l_cur, i, l_dt);         -- DATE
        ELSE          DBMS_SQL.DEFINE_COLUMN(l_cur, i, l_vc, 32767);  -- VARCHAR2/others as string
      END CASE;
    END LOOP;

    -- 5) build JSON array
    l_out := '[';

    DECLARE
      l_rc INTEGER;
      l_name VARCHAR2(4000);
    BEGIN
      l_rc := DBMS_SQL.EXECUTE(l_cur);

      WHILE DBMS_SQL.FETCH_ROWS(l_cur) > 0 LOOP
        IF l_first_row THEN
          l_first_row := FALSE;
        ELSE
          l_out := l_out || ',';
        END IF;

        l_out := l_out || '{';

        FOR i IN 1 .. l_col_cnt LOOP
          l_name := l_desc(i).col_name;

          IF i > 1 THEN
            l_out := l_out || ',';
          END IF;

          -- "colName": value
          l_out := l_out || '"' || REPLACE(l_name,'"','\"') || '":';

          CASE l_desc(i).col_type
            WHEN 2 THEN
              DBMS_SQL.COLUMN_VALUE(l_cur, i, l_num);
              IF l_num IS NULL THEN
                l_out := l_out || 'null';
              ELSE
                l_out := l_out || TO_CHAR(l_num, 'TM9', 'NLS_NUMERIC_CHARACTERS=.,');
              END IF;

            WHEN 12 THEN
              DBMS_SQL.COLUMN_VALUE(l_cur, i, l_dt);
              IF l_dt IS NULL THEN
                l_out := l_out || 'null';
              ELSE
                l_out := l_out || '"' || TO_CHAR(l_dt, 'YYYY-MM-DD"T"HH24:MI:SS') || '"';
              END IF;

            ELSE
              DBMS_SQL.COLUMN_VALUE(l_cur, i, l_vc);
              IF l_vc IS NULL THEN
                l_out := l_out || 'null';
              ELSE
                -- escape JSON string
                l_out := l_out || '"' ||
                         REPLACE(
                           REPLACE(
                             REPLACE(l_vc, '\', '\\'),
                           '"','\"'),
                         CHR(10), '\n')
                         || '"';
              END IF;
          END CASE;
        END LOOP;

        l_out := l_out || '}';
      END LOOP;
    END;

    l_out := l_out || ']';

    DBMS_SQL.CLOSE_CURSOR(l_cur);
    RETURN l_out;

  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      RETURN '[]';
    WHEN OTHERS THEN
      IF DBMS_SQL.IS_OPEN(l_cur) THEN
        DBMS_SQL.CLOSE_CURSOR(l_cur);
      END IF;
      RAISE;
  END get_instance_rows_json;
 


  FUNCTION get_instance_row(
    p_procedureid IN NUMBER,
    p_instance_id IN VARCHAR2
  ) RETURN instance_rows_t PIPELINED
  IS
    l_schema        VARCHAR2(128);
    l_table         VARCHAR2(128);
    l_dml           VARCHAR2(10);
    l_instance_col  VARCHAR2(128);

    l_sql           CLOB;
    c               INTEGER;
    col_cnt         INTEGER;
    desc_tab        DBMS_SQL.DESC_TAB2;

    v_vc            VARCHAR2(4000);
    v_num           NUMBER;
    v_dt            DATE;

    row_no          NUMBER := 0;
    status          INTEGER;
  BEGIN
    SELECT schema, table_name, dml
      INTO l_schema, l_table, l_dml
      FROM k2_procedure_configurations
     WHERE procedureid = p_procedureid;

    l_instance_col := UPPER(TRIM(l_dml)) || '_WF_INSTANCE_ID';

    l_sql :=
      'SELECT t.* '||
      '  FROM '||DBMS_ASSERT.ENQUOTE_NAME(l_schema, FALSE)||'.'||DBMS_ASSERT.ENQUOTE_NAME(l_table, FALSE)||' t '||
      ' WHERE t.'||DBMS_ASSERT.ENQUOTE_NAME(l_instance_col, FALSE)||' = :b1';

    c := DBMS_SQL.OPEN_CURSOR;
    DBMS_SQL.PARSE(c, l_sql, DBMS_SQL.NATIVE);
    DBMS_SQL.BIND_VARIABLE(c, ':b1', p_instance_id);

    DBMS_SQL.DESCRIBE_COLUMNS2(c, col_cnt, desc_tab);

    -- Define columns
    FOR i IN 1 .. col_cnt LOOP
      CASE desc_tab(i).col_type
        WHEN 2  THEN DBMS_SQL.DEFINE_COLUMN(c, i, v_num);        -- NUMBER
        WHEN 12 THEN DBMS_SQL.DEFINE_COLUMN(c, i, v_dt);         -- DATE
        ELSE         DBMS_SQL.DEFINE_COLUMN(c, i, v_vc, 4000);   -- others as string
      END CASE;
    END LOOP;

    status := DBMS_SQL.EXECUTE(c);

    WHILE DBMS_SQL.FETCH_ROWS(c) > 0 LOOP
      row_no := row_no + 1;

      FOR i IN 1 .. col_cnt LOOP
        CASE desc_tab(i).col_type
          WHEN 2 THEN
            DBMS_SQL.COLUMN_VALUE(c, i, v_num);
            PIPE ROW (instance_rows(row_no, desc_tab(i).col_name,
                               CASE WHEN v_num IS NULL THEN NULL ELSE TO_CHAR(v_num) END));
          WHEN 12 THEN
            DBMS_SQL.COLUMN_VALUE(c, i, v_dt);
            PIPE ROW (instance_rows(row_no, desc_tab(i).col_name,
                               CASE WHEN v_dt IS NULL THEN NULL ELSE TO_CHAR(v_dt,'YYYY-MM-DD HH24:MI:SS') END));
          ELSE
            DBMS_SQL.COLUMN_VALUE(c, i, v_vc);
            PIPE ROW (instance_rows(row_no, desc_tab(i).col_name, v_vc));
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

PROCEDURE TABLE_UPDATE(
    p_table_name IN VARCHAR2,
    p_columns IN VARCHAR2,
    p_values IN VARCHAR2,
    p_conditions IN VARCHAR2)
AS
    sql_query VARCHAR2(1000);
    v_columns dbms_sql.varchar2_table;
    v_values dbms_sql.varchar2_table;
    l_count INTEGER;
BEGIN
    -- Splitting columns and values into arrays
    SELECT regexp_substr(p_columns, '[^,]+', 1, level) BULK COLLECT INTO v_columns
    FROM dual
    CONNECT BY regexp_substr(p_columns, '[^,]+', 1, level) IS NOT NULL;

    SELECT regexp_substr(p_values, '[^,]+', 1, level) BULK COLLECT INTO v_values
    FROM dual
    CONNECT BY regexp_substr(p_values, '[^,]+', 1, level) IS NOT NULL;

    -- Ensure both arrays have the same length
    IF v_columns.COUNT != v_values.COUNT THEN
        RAISE_APPLICATION_ERROR(-20001, 'Mismatched columns and values count.');
    END IF;

    -- Constructing SQL query
    sql_query := 'UPDATE ' || p_table_name || ' SET ';

    FOR i IN 1..v_columns.COUNT LOOP
        sql_query := sql_query || v_columns(i) || ' = ''' || REPLACE(v_values(i), '''', '''''') || '''';
        IF i < v_columns.COUNT THEN
            sql_query := sql_query || ', ';
        END IF;
    END LOOP;

    sql_query := sql_query || ' WHERE ' || p_conditions;

    -- Executing dynamic SQL
    EXECUTE IMMEDIATE sql_query;

    -- Optional: Output the executed SQL for debugging
    -- DBMS_OUTPUT.PUT_LINE(sql_query);
EXCEPTION
    WHEN OTHERS THEN
        -- Error handling
        DBMS_OUTPUT.PUT_LINE('An error occurred: ' || SQLERRM);
        -- Re-raise the exception
        RAISE;
END TABLE_UPDATE;

PROCEDURE  K2_PROC_CFG (
  p_action           IN VARCHAR2,   -- 'I' | 'U' | 'D'
  p_application_id   NUMBER,
  p_procedureid      NUMBER,
  p_schema           VARCHAR2,
  p_table_name       VARCHAR2,
  p_subject_column   VARCHAR2,
  p_workflow_status  VARCHAR2,
  p_dml              VARCHAR2
) IS
BEGIN
   
  IF UPPER(p_action) = 'I' THEN

    INSERT INTO mopa_apex.k2_procedure_configurations
      ( application_id,
        procedureid,
        schema,
        table_name,
        subject_column,
        workflow_status,
        dml )
    VALUES
      ( p_application_id,
        p_procedureid,
        p_schema,
        p_table_name,
        p_subject_column,
        p_workflow_status,
        p_dml );

  ELSIF UPPER(p_action) = 'U' THEN

    UPDATE mopa_apex.k2_procedure_configurations
       SET schema          = p_schema,
           table_name      = p_table_name,
           subject_column  = p_subject_column,
           workflow_status = p_workflow_status,
           dml             = p_dml
     WHERE application_id = p_application_id
       AND procedureid    = p_procedureid;

  ELSIF UPPER(p_action) = 'D' THEN

    DELETE FROM mopa_apex.k2_procedure_configurations
     WHERE application_id = p_application_id
       AND procedureid    = p_procedureid;

  ELSE
    RAISE_APPLICATION_ERROR(
      -20001,
      'Invalid action. Use I (Insert), U (Update), or D (Delete)'
    );
  END IF;

END K2_PROC_CFG;

PROCEDURE add_wf_instance_col (
    p_schema      IN VARCHAR2,
    p_table_name  IN VARCHAR2,
    p_dml_prefix  IN VARCHAR2   -- e.g. 'I' or 'U' or 'D'
) IS
    v_count       NUMBER;
    v_owner       VARCHAR2(128) := UPPER(TRIM(p_schema));
    v_table       VARCHAR2(128) := UPPER(TRIM(p_table_name));
    v_prefix      VARCHAR2(30)  := UPPER(TRIM(p_dml_prefix));
    v_col_name    VARCHAR2(128);
BEGIN
    v_col_name := v_prefix || '_WF_INSTANCE_ID';

    SELECT COUNT(*)
      INTO v_count
      FROM all_tab_columns
     WHERE owner       = v_owner
       AND table_name  = v_table
       AND column_name = v_col_name;

    IF v_count = 0 THEN
        EXECUTE IMMEDIATE
            'ALTER TABLE ' || dbms_assert.schema_name(v_owner) || '.' ||
            dbms_assert.simple_sql_name(v_table) ||
            ' ADD (' || dbms_assert.simple_sql_name(v_col_name) || ' VARCHAR2(200 CHAR))';
    END IF;

EXCEPTION
    WHEN OTHERS THEN
        -- optional: raise with clearer message
        RAISE_APPLICATION_ERROR(
            -20002,
            'ensure_wf_instance_col failed for '||v_owner||'.'||v_table||
            ' column '||v_col_name||' - '||SQLERRM
        );
END add_wf_instance_col;

PROCEDURE set_workflow_trigger_status (
    p_schema           IN VARCHAR2,
    p_table_name       IN VARCHAR2,
    p_dml_prefix       IN VARCHAR2,  -- I / U / D
    p_workflow_status  IN VARCHAR2   -- 'Y' enable, 'N' disable
) IS
    v_owner        VARCHAR2(128) := UPPER(TRIM(p_schema));
    v_table        VARCHAR2(128) := UPPER(TRIM(p_table_name));
    v_prefix       VARCHAR2(30)  := UPPER(TRIM(p_dml_prefix));
    v_trg_name     VARCHAR2(128);
BEGIN
    v_trg_name := v_table || '_WORKFLOW_' || v_prefix;

    IF UPPER(TRIM(p_workflow_status)) = 'N' THEN
        EXECUTE IMMEDIATE
            'ALTER TRIGGER ' ||
            dbms_assert.schema_name(v_owner) || '.' ||
            dbms_assert.simple_sql_name(v_trg_name) ||
            ' DISABLE';
    ELSE
        EXECUTE IMMEDIATE
            'ALTER TRIGGER ' ||
            dbms_assert.schema_name(v_owner) || '.' ||
            dbms_assert.simple_sql_name(v_trg_name) ||
            ' ENABLE';
    END IF;

EXCEPTION
    WHEN OTHERS THEN
        RAISE_APPLICATION_ERROR(
            -20004,
            'set_workflow_trigger_status failed for ' ||
            v_owner || '.' || v_trg_name ||
            ' (STATUS=' || p_workflow_status || ') - ' || SQLERRM
        );
END set_workflow_trigger_status; 

 FUNCTION get_active_assinees(p_procedure_instance_id NUMBER)
RETURN SYS.ODCIVARCHAR2LIST PIPELINED
IS
    TYPE t_active_users IS TABLE OF VARCHAR2(100) INDEX BY VARCHAR2(100);
    v_active_users t_active_users;
    v_user VARCHAR2(100);
    v_delegated_to VARCHAR2(100);
    
    CURSOR c_action_history IS
        SELECT UPPER(ACTIONER) AS ACTIONER,
               UPPER(ACTION_TAKEN) AS ACTION_TAKEN,
               UPPER(DELEGATEDTO) AS DELEGATEDTO,
               UPPER(ACTION_COMMENT) AS ACTION_COMMENT,
               ACTION_DATE,
               -- Calculate DELEGATEDTO based on ACTION_TAKEN
               DECODE(UPPER(ACTION_TAKEN),
                      'START', UPPER(ACTIONER),
                      'ASSIGNING', UPPER(TRIM(SUBSTR(ACTION_COMMENT, INSTR(ACTION_COMMENT, 'ASSIGNING TO ') + 13))),
                      UPPER(DELEGATEDTO)) AS CALCULATED_DELEGATEDTO
        FROM TABLE(mopa_apex.k2_pkg_configurations.GET_ACTION_HISTORY(p_procedure_instance_id))
        WHERE UPPER(ACTION_TAKEN) != 'START'  -- Exclude START actions
        ORDER BY ACTION_DATE;
BEGIN
    -- Process actions in chronological order
    FOR rec IN c_action_history LOOP
        
        v_delegated_to := rec.CALCULATED_DELEGATEDTO;
        
        IF rec.ACTION_TAKEN = 'ASSIGNING' THEN
            -- Add assigned user to array
            IF v_delegated_to IS NOT NULL AND v_delegated_to != '-' THEN
                v_active_users(v_delegated_to) := v_delegated_to;
            END IF;
            
        ELSIF rec.ACTION_TAKEN = 'REDIRECT' THEN
            -- Remove the ACTIONER (who redirected) and add new DELEGATEDTO
            IF rec.ACTIONER IS NOT NULL THEN
                -- Remove the person who redirected
                IF v_active_users.EXISTS(rec.ACTIONER) THEN
                    v_active_users.DELETE(rec.ACTIONER);
                END IF;
            END IF;
            
            -- Add the new person
            IF v_delegated_to IS NOT NULL AND v_delegated_to != '-' THEN
                v_active_users(v_delegated_to) := v_delegated_to;
            END IF;
            
        ELSIF rec.ACTION_TAKEN = 'SHARE' THEN
            -- Add the shared user (keep existing users)
            IF v_delegated_to IS NOT NULL AND v_delegated_to != '-' THEN
                v_active_users(v_delegated_to) := v_delegated_to;
            END IF;
        END IF;
    END LOOP;
    
    -- Return all active users
    v_user := v_active_users.FIRST;
    WHILE v_user IS NOT NULL LOOP
        PIPE ROW(v_user);
        v_user := v_active_users.NEXT(v_user);
    END LOOP;
    
    RETURN;
    
END get_active_assinees; 
 

PROCEDURE INSERT_ACTION_HISTORY     (P_PROCEDUREINSTANCEID    IN NUMBER,
                                     P_ACTIONER  IN VARCHAR2,
                                     P_ACTION    IN VARCHAR2 ,
                                     P_COMMENT    IN VARCHAR2,
                                     P_STATUS OUT VARCHAR2 ) 
  
IS                                     
    l_resp      CLOB;
    l_body      CLOB;
    l_rest_url  VARCHAR2(1000);

    l_main_obj  json_object_t;
    l_params    json_array_t;
BEGIN
    ------------------------------------------------------------------
    -- 1. Build URL
    ------------------------------------------------------------------
    K2_PKG_CONFIGURATIONS.G_WF_LINK := GET_WF_SERVER('K2_API');
    l_rest_url := K2_PKG_CONFIGURATIONS.G_WF_LINK ||
                  '/Extension/InsertActionHistory';

    ------------------------------------------------------------------
    -- 2. Create main JSON object
    ------------------------------------------------------------------
    l_main_obj := json_object_t();

    l_main_obj.put('ProcedureInstanceId',      P_PROCEDUREINSTANCEID);
    l_main_obj.put('Actioner',  P_ACTIONER);
    l_main_obj.put('action',        P_ACTION);
    l_main_obj.put('comment',       P_COMMENT);

  
    l_body := l_main_obj.to_clob;

    ------------------------------------------------------------------
    -- 5. Set headers for API call
    ------------------------------------------------------------------
    apex_web_service.g_request_headers.delete;

    apex_web_service.set_request_headers(
        p_name_01  => 'Content-Type',
        p_value_01 => 'application/json',
        p_reset    => TRUE
    );

    ------------------------------------------------------------------
    -- 6. Call REST API (PUT)
    ------------------------------------------------------------------
    l_resp := apex_web_service.make_rest_request(
                  p_url         => l_rest_url,
                  p_http_method => 'POST',
                  p_body        => l_body );

 
    P_STATUS := apex_web_service.g_status_code;

EXCEPTION
    WHEN OTHERS THEN
        APEX_DEBUG.LOG_MESSAGE(
            p_message => 'INSERT_ACTION_HISTORY ERROR: ' || SQLERRM,
            p_level   => 1
        );
        RAISE;
END INSERT_ACTION_HISTORY;

END K2_PKG_CONFIGURATIONS;
/