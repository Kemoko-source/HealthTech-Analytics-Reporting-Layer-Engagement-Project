-- Run before presenting any figures: are they current and safe to use?
-- status is OK, UPDATING, STALE or NOT READY; message says why in plain words.
SELECT status, message, figures_as_of, latest_visit_in_figures,
       visits_in_figures, rows_set_aside, last_attempt_error
FROM reporting.data_status;
