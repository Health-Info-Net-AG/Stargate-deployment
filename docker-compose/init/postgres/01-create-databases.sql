-- Create databases for each service
CREATE DATABASE smimekeys_client;
CREATE DATABASE policy;
CREATE DATABASE irisagent;
CREATE DATABASE mxengine;
CREATE DATABASE keycloak;
CREATE DATABASE dashboard;
CREATE DATABASE stalwart;
-- Stalwart 1.x; upgraded boxes get it from scripts/stalwart-migrate.sh.
CREATE DATABASE stalwart_v1;
CREATE DATABASE idagent;
CREATE DATABASE idagent_keri;

-- Grant privileges (using default postgres user)
GRANT ALL PRIVILEGES ON DATABASE smimekeys_client TO postgres;
GRANT ALL PRIVILEGES ON DATABASE policy TO postgres;
GRANT ALL PRIVILEGES ON DATABASE irisagent TO postgres;
GRANT ALL PRIVILEGES ON DATABASE mxengine TO postgres;
GRANT ALL PRIVILEGES ON DATABASE keycloak TO postgres;
GRANT ALL PRIVILEGES ON DATABASE dashboard TO postgres;
GRANT ALL PRIVILEGES ON DATABASE stalwart TO postgres;
GRANT ALL PRIVILEGES ON DATABASE stalwart_v1 TO postgres;
GRANT ALL PRIVILEGES ON DATABASE idagent TO postgres;
GRANT ALL PRIVILEGES ON DATABASE idagent_keri TO postgres;
