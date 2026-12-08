CREATE SCHEMA IF NOT EXISTS fraud_detection;

CREATE TABLE IF NOT EXISTS fraud_detection.deployments (
    version             SERIAL PRIMARY KEY,
    model_name          TEXT NOT NULL,
    algorithm           TEXT,
    balancing           TEXT,
    artifact            BYTEA NOT NULL,
    sha256              CHAR(64) NOT NULL UNIQUE,
    features            JSONB,
    threshold           DOUBLE PRECISION,
    warning_threshold   DOUBLE PRECISION,
    rule_settings       JSONB,
    metrics             JSONB,
    passed_quality_gate BOOLEAN,
    mode                TEXT NOT NULL,
    library_versions    JSONB,
    trained_on_rows     INTEGER,
    model_features      JSONB NOT NULL DEFAULT '[]',
    deployed_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    is_active           BOOLEAN NOT NULL DEFAULT FALSE
);

CREATE TABLE IF NOT EXISTS fraud_detection.transactions (
    "Transaction_ID"          TEXT NOT NULL,
    "Gender"                  TEXT,
    "Age"                     INTEGER,
    "State"                   TEXT,
    "City"                    TEXT,
    "Account_Type"            TEXT,
    "Transaction_Date"        TEXT,
    "Transaction_Time"        TEXT,
    "Transaction_Amount"      DOUBLE PRECISION,
    "Transaction_Type"        TEXT,
    "Merchant_Category"       TEXT,
    "Account_Balance"         DOUBLE PRECISION,
    "Transaction_Device"      TEXT,
    "Transaction_Location"    TEXT,
    "Device_Type"             TEXT,
    "Transaction_Description" TEXT,
    received_at               TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS transactions_id ON fraud_detection.transactions ("Transaction_ID");
CREATE INDEX IF NOT EXISTS transactions_received ON fraud_detection.transactions (received_at);

CREATE TABLE IF NOT EXISTS fraud_detection.scores (
    id              BIGSERIAL PRIMARY KEY,
    transaction_id  TEXT NOT NULL,
    model_version   INTEGER REFERENCES fraud_detection.deployments(version),
    fraud_score     DOUBLE PRECISION,
    predicted_class SMALLINT,
    fraud_status    TEXT NOT NULL,
    triggered_rules TEXT,
    top_reasons     TEXT,
    error           TEXT,
    audit_sample    BOOLEAN NOT NULL DEFAULT FALSE,
    mode            TEXT,
    source          TEXT NOT NULL,
    run_id          INTEGER,
    received_at     TIMESTAMPTZ,
    scored_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS scores_transaction ON fraud_detection.scores (transaction_id);
CREATE INDEX IF NOT EXISTS scores_received ON fraud_detection.scores (received_at);
CREATE INDEX IF NOT EXISTS scores_source ON fraud_detection.scores (source);

CREATE TABLE IF NOT EXISTS fraud_detection.fraud_cases (
    id             BIGSERIAL PRIMARY KEY,
    transaction_id TEXT NOT NULL,
    decision       TEXT NOT NULL CHECK (decision IN ('fraud', 'legit', 'review')),
    source         TEXT NOT NULL,
    note           TEXT,
    decided_by     TEXT,
    decided_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS fraud_cases_transaction ON fraud_detection.fraud_cases (transaction_id);

CREATE TABLE IF NOT EXISTS fraud_detection.training_reference (
    role  TEXT NOT NULL,
    row   JSONB NOT NULL,
    score DOUBLE PRECISION,
    label SMALLINT
);

CREATE TABLE IF NOT EXISTS fraud_detection.job_runs (
    run_id        SERIAL PRIMARY KEY,
    model_version INTEGER,
    started_at    TIMESTAMPTZ NOT NULL,
    finished_at   TIMESTAMPTZ,
    rows_read     INTEGER,
    rows_scored   INTEGER,
    rows_failed   INTEGER,
    status        TEXT NOT NULL,
    message       TEXT
);

CREATE TABLE IF NOT EXISTS fraud_detection.check_results (
    check_date   DATE NOT NULL,
    area         TEXT NOT NULL,
    check_name   TEXT NOT NULL,
    value        DOUBLE PRECISION,
    status       TEXT NOT NULL,
    owner        TEXT,
    message      TEXT,
    detail       JSONB,
    computed_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    notified_at  TIMESTAMPTZ,
    ack_status   TEXT,
    ack_note     TEXT,
    PRIMARY KEY (check_date, check_name)
);

CREATE OR REPLACE FUNCTION fraud_detection.record_deployment() RETURNS trigger AS $$
BEGIN
    UPDATE fraud_detection.deployments SET is_active = FALSE WHERE is_active;
    INSERT INTO fraud_detection.deployments
        (model_name, algorithm, balancing, artifact, sha256, features, threshold, warning_threshold, rule_settings,
         metrics, passed_quality_gate, mode, library_versions, trained_on_rows, is_active)
    VALUES
        (NEW.model_name, NEW.algorithm, NEW.balancing, NEW.artifact, NEW.sha256, NEW.features, NEW.threshold,
         NEW.warning_threshold, NEW.rule_settings, NEW.metrics, NEW.passed_quality_gate,
         CASE WHEN NEW.passed_quality_gate THEN 'production' ELSE 'shadow' END,
         NEW.library_versions, NEW.trained_on_rows, TRUE)
    ON CONFLICT (sha256) DO UPDATE SET is_active = TRUE;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION fraud_detection.record_deployment_feature() RETURNS trigger AS $$
BEGIN
    UPDATE fraud_detection.deployments
    SET model_features = model_features || jsonb_build_array(to_jsonb(NEW) - 'model_name')
    WHERE is_active AND NOT model_features @> jsonb_build_array(jsonb_build_object('feature', NEW.feature));
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$
BEGIN
    IF to_regclass('fraud_detection.model') IS NULL THEN
        RAISE NOTICE 'Run the notebook first (it creates fraud_detection.model), then run this file again.';
        RETURN;
    END IF;
    DROP TRIGGER IF EXISTS record_deployment ON fraud_detection.model;
    CREATE TRIGGER record_deployment AFTER INSERT ON fraud_detection.model
        FOR EACH ROW EXECUTE FUNCTION fraud_detection.record_deployment();
    DROP TRIGGER IF EXISTS record_deployment_feature ON fraud_detection.model_features;
    CREATE TRIGGER record_deployment_feature AFTER INSERT ON fraud_detection.model_features
        FOR EACH ROW EXECUTE FUNCTION fraud_detection.record_deployment_feature();
    INSERT INTO fraud_detection.deployments
        (model_name, algorithm, balancing, artifact, sha256, features, threshold, warning_threshold, rule_settings,
         metrics, passed_quality_gate, mode, library_versions, trained_on_rows, model_features, is_active)
    SELECT m.model_name, m.algorithm, m.balancing, m.artifact, m.sha256, m.features, m.threshold, m.warning_threshold,
           m.rule_settings, m.metrics, m.passed_quality_gate,
           CASE WHEN m.passed_quality_gate THEN 'production' ELSE 'shadow' END,
           m.library_versions, m.trained_on_rows,
           COALESCE((SELECT jsonb_agg(to_jsonb(f) - 'model_name') FROM fraud_detection.model_features f
                     WHERE f.model_name = m.model_name), '[]'),
           TRUE
    FROM fraud_detection.model m
    WHERE NOT EXISTS (SELECT 1 FROM fraud_detection.deployments);
END $$;
