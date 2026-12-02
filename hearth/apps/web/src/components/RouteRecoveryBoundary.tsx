import { Component, type ReactNode } from 'react';
import { Link } from 'react-router-dom';
import { refreshFailedRouteAssets } from '../runtime/routeAssets';

export class RouteRecoveryBoundary extends Component<
  { path: string; children: ReactNode },
  { path: string; failed: boolean; retrying: boolean }
> {
  override state = { path: this.props.path, failed: false, retrying: false };
  private request: AbortController | null = null;

  static getDerivedStateFromProps(props: { path: string }, state: { path: string }) {
    return props.path === state.path ? null : { path: props.path, failed: false, retrying: false };
  }

  static getDerivedStateFromError() {
    return { failed: true };
  }

  private cancelRetry() {
    this.request?.abort();
    this.request = null;
  }

  override componentDidUpdate(previous: { path: string }) {
    if (previous.path !== this.props.path) this.cancelRetry();
  }

  override componentWillUnmount() {
    this.cancelRetry();
  }

  private retry = async () => {
    if (this.request !== null) return;
    const request = new AbortController();
    this.request = request;
    this.setState({ retrying: true });
    const timeout = window.setTimeout(() => request.abort(), 5_000);
    try {
      await refreshFailedRouteAssets(request.signal);
      if (this.request === request) window.location.reload();
    } finally {
      window.clearTimeout(timeout);
    }
  };

  override render() {
    if (!this.state.failed) return this.props.children;
    return (
      <section className="state-panel" aria-labelledby="page-unavailable">
        <h1 id="page-unavailable">This page couldn’t open</h1>
        <p>Try loading it again, or return to Today.</p>
        <button
          className="primary-action focusable"
          data-focus-entry="true"
          data-focus-id="page-retry"
          data-focus-down="page-today"
          type="button"
          disabled={this.state.retrying}
          onClick={this.retry}
        >
          {this.state.retrying ? 'Loading…' : 'Try again'}
        </button>
        <Link
          className="text-action focusable"
          to="/today"
          data-focus-id="page-today"
          data-focus-up="page-retry"
        >
          Return to Today
        </Link>
      </section>
    );
  }
}
