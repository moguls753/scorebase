# Keep Ahoy's transport, payload limits and API clock checks on both event routes.
class AhoyEventsController < Ahoy::EventsController
  wrap_parameters false
  protect_from_forgery with: :exception
  rescue_from(ActionController::InvalidAuthenticityToken) { head :unprocessable_content }

  def create
    return head :bad_request if params.key?(:events_json) && !params[:events_json].is_a?(String)

    # Ahoy otherwise accepts a client-selected visit before the cookieless lookup.
    request.delete_header("HTTP_AHOY_VISIT")
    request.delete_header("HTTP_AHOY_VISITOR")
    request.params.except!("visit_token", "visitor_token")

    return super if ahoy.exclude?

    # Ahoy looks up the visit before Store#track_event. SQLite's immediate
    # transaction also serializes first events across worker processes.
    Ahoy::Visit.transaction { super }
  end

  private

  # Rails instrumentation parses parameters before rescue_from can handle them.
  # Parser errors can echo untrusted form values into exception logs.
  def process_action(...)
    request.parameters
  rescue ActionController::BadRequest, ActionDispatch::Http::Parameters::ParseError
    head :bad_request
  else
    super
  end
end
