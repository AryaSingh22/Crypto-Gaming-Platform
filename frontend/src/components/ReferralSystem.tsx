import { useState } from 'react'
import { encodeFunctionData } from 'viem'
import { fmt, referrals } from '@/lib/contracts'
import { useGame, useLive, Action } from '@/lib/platform'
import { Result } from './GameSection'
export default function ReferralSystem() {
  const { address, send } = useGame()
  const [code, setCode] = useState('')
  const [friend, setFriend] = useState('')
  const data = useLive(
    'referrals',
    () =>
      Promise.all([
        referrals.read.userReferralCodes([address!]),
        referrals.read.getUserReferralData([address!]),
      ]),
    !!address,
  )
  return (
    <section className="panel stack">
      <h2>Referrals</h2>
      <p>
        Share your code to earn GAME when a referred player buys lottery tickets on this local chain.
      </p>
      <Result error={data.isError}>
        {data.data?.[0] ? (
          <>
            <strong>Your code · {data.data[0]}</strong>
            <p>
              {String(data.data[1].totalReferrals)} referrals · {fmt(data.data[1].totalRewards)} GAME
              earned
            </p>
          </>
        ) : (
          <>
            <label>
              Your code
              <input value={code} maxLength={20} onChange={(e) => setCode(e.target.value.trim())} />
            </label>
            <label>
              Friend’s code (optional)
              <input value={friend} maxLength={20} onChange={(e) => setFriend(e.target.value.trim())} />
            </label>
            <Action
              disabled={!code || code === friend || !data.data}
              onClick={() =>
                send({
                  to: referrals.address,
                  data: encodeFunctionData({
                    abi: referrals.abi,
                    functionName: 'registerWithReferral',
                    args: [friend, code],
                  }),
                  success: 'Referral code registered',
                })
              }
            >
              Register code
            </Action>
          </>
        )}
      </Result>
    </section>
  )
}
