// VOXIS 4.0 DENSE — Model Setup Gate
// All models are hard-coded and bundled locally.
// No download required. Renders children immediately.

interface Props { children: React.ReactNode; }

export default function ModelSetupGate({ children }: Props) {
  // All models are pre-installed — pass through directly
  return <>{children}</>;
}
