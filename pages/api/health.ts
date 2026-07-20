import { type NextApiRequest, type NextApiResponse } from 'next'

export default async function handler(_req: NextApiRequest, res: NextApiResponse) {
  try {
    // Light check — just confirm the process is alive
    res.status(200).json({ status: 'ok', timestamp: Date.now() })
  } catch {
    res.status(503).json({ status: 'error' })
  }
}
